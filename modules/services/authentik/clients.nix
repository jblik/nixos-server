{
  config,
  lib,
  pkgs,
  ...
}:
let
  h = config.host;
  issuer = name: "https://auth.steenblik.ch/application/o/${name}/";
  discovery = name: "${issuer name}.well-known/openid-configuration";
  secret = name: config.sops.secrets."authentik-client-${name}".path;
  placeholder = name: config.sops.placeholder."authentik-client-${name}";
in
{
  config = lib.mkIf h.authentik.enable (
    lib.mkMerge [
      (lib.mkIf h.microbin.enable {
        systemd.services.microbin.serviceConfig.UnsetEnvironment = [
          "MICROBIN_BASIC_AUTH_USERNAME"
          "MICROBIN_BASIC_AUTH_PASSWORD"
          "MICROBIN_UPLOADER_PASSWORD"
        ];
      })
      (lib.mkIf h.immich.enable {
        services.immich.settings = {
          oauth = {
            enabled = true;
            issuerUrl = issuer "immich";
            clientId = "immich";
            clientSecret._secret = secret "immich";
            scope = "openid email profile";
            buttonText = "Sign in with Authentik";
            autoLaunch = true;
            autoRegister = true;
          };
          passwordLogin.enabled = false;
        };
        sops.secrets.authentik-client-immich.restartUnits = [ "immich-server.service" ];
      })
      (lib.mkIf h.ai.enable {
        services.open-webui = {
          environment = {
            OAUTH_CLIENT_ID = "open-webui";
            OPENID_PROVIDER_URL = discovery "open-webui";
            OAUTH_PROVIDER_NAME = "Authentik";
            OAUTH_SCOPES = "openid email profile";
            ENABLE_OAUTH_SIGNUP = "True";
            OAUTH_MERGE_ACCOUNTS_BY_EMAIL = "True";
            ENABLE_LOGIN_FORM = "False";
            ENABLE_OAUTH_ROLE_MANAGEMENT = "True";
            OAUTH_ROLES_CLAIM = "groups";
            OAUTH_ALLOWED_ROLES = "sso-users";
            OAUTH_ADMIN_ROLES = "authentik Admins";
          };
          environmentFile = config.sops.templates."open-webui-oidc.env".path;
        };
        sops.templates."open-webui-oidc.env" = {
          restartUnits = [ "open-webui.service" ];
          content = "OAUTH_CLIENT_SECRET=${placeholder "open-webui"}\n";
        };
      })
      (lib.mkIf h.paperless.enable {
        services.paperless = {
          environmentFile = lib.mkForce config.sops.templates."paperless-oidc.env".path;
          settings = {
            PAPERLESS_APPS = "allauth.socialaccount.providers.openid_connect";
            PAPERLESS_DISABLE_REGULAR_LOGIN = true;
            PAPERLESS_REDIRECT_LOGIN_TO_SSO = true;
            PAPERLESS_SOCIAL_AUTO_SIGNUP = true;
            PAPERLESS_SOCIAL_ACCOUNT_SYNC_SUPERUSER_GROUP = "authentik Admins";
          };
        };
        sops.templates."paperless-oidc.env" = {
          restartUnits = [
            "paperless-web.service"
            "paperless-scheduler.service"
            "paperless-consumer.service"
            "paperless-task-queue.service"
          ];
          content = ''
            ${config.sops.placeholder."paperless.env"}
            PAPERLESS_SOCIALACCOUNT_PROVIDERS='${
              builtins.toJSON {
                openid_connect = {
                  APPS = [
                    {
                      provider_id = "authentik";
                      name = "Authentik";
                      client_id = "paperless";
                      secret = placeholder "paperless";
                      settings = {
                        server_url = discovery "paperless";
                        email_authentication = true;
                      };
                    }
                  ];
                };
              }
            }'
          '';
        };
      })
      (lib.mkIf h.dashboard.enable {
        sops.secrets.authentik-client-grafana = {
          owner = "grafana";
          restartUnits = [ "grafana.service" ];
        };
        services.grafana.settings = {
          auth = {
            disable_login_form = true;
            oauth_auto_login = true;
          };
          "auth.generic_oauth" = {
            enabled = true;
            name = "Authentik";
            client_id = "grafana";
            client_secret = "$__file{${secret "grafana"}}";
            scopes = "openid email profile";
            auth_url = "https://auth.steenblik.ch/application/o/authorize/";
            token_url = "https://auth.steenblik.ch/application/o/token/";
            api_url = "https://auth.steenblik.ch/application/o/userinfo/";
            use_pkce = true;
            allow_sign_up = true;
            role_attribute_path = "contains(groups[*], 'authentik Admins') && 'Admin' || 'Viewer'";
          };
        };
      })
      (lib.mkIf h.forgejo.enable {
        services.forgejo.settings = {
          service = {
            DISABLE_REGISTRATION = lib.mkForce false;
            ALLOW_ONLY_EXTERNAL_REGISTRATION = true;
            ENABLE_INTERNAL_SIGNIN = false;
            ENABLE_BASIC_AUTHENTICATION = false;
          };
          oauth2_client = {
            ENABLE_AUTO_REGISTRATION = true;
            ACCOUNT_LINKING = "auto";
            USERNAME = "preferred_username";
          };
        };
        sops.secrets.authentik-client-forgejo.restartUnits = [ "forgejo.service" ];
        systemd.services.forgejo = {
          after = [
            "authentik.service"
            "nginx.service"
          ];
          wants = [ "authentik.service" ];
          serviceConfig.LoadCredential = [ "authentik-client:${secret "forgejo"}" ];
          serviceConfig.TimeoutStartSec = 300;
          preStart = lib.mkAfter ''
            ${pkgs.python3}/bin/python3 ${./forgejo.py} \
              ${lib.getExe config.services.forgejo.package} \
              ${config.services.forgejo.customDir}/conf/app.ini \
              ${discovery "forgejo"}
          '';
        };
      })
    ]
  );
}
