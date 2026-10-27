{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  cfg = config.host.authentik;
  applications = import ./applications.nix { inherit config lib; };
  blueprint = pkgs.writeText "server.yaml" (import ./blueprint.nix { inherit lib applications; });
  secrets = [
    "authentik-secret-key"
    "authentik-bootstrap-password"
    "authentik-user-password"
  ]
  ++ map (name: "authentik-client-${name}") (lib.attrNames applications.oidc);
  envName = name: lib.toUpper (lib.replaceStrings [ "-" ] [ "_" ] name);
in
{
  imports = [
    inputs.authentik-nix.nixosModules.default
    ./clients.nix
    ./proxy.nix
  ];

  config = lib.mkIf cfg.enable {
    services.authentik = {
      enable = true;
      environmentFile = config.sops.templates."authentik.env".path;
      settings = {
        listen = {
          http = "127.0.0.1:${toString cfg.port}";
          https = "127.0.0.1:9443";
          metrics = "127.0.0.1:9300";
          trusted_proxy_cidrs = [
            "127.0.0.1/32"
            "::1/128"
          ];
        };
        disable_startup_analytics = true;
        avatars = "initials";
        blueprints_dir = pkgs.runCommand "authentik-blueprints" { } ''
          mkdir -p "$out/local"
          cp -rL ${config.services.authentik.authentikComponents.staticWorkdirDeps}/blueprints/. "$out/"
          cp ${blueprint} "$out/local/server.yaml"
        '';
      };
    };

    sops.secrets = lib.genAttrs secrets (name: {
      sopsFile = ../../../secrets/authentik.yaml;
      restartUnits = [
        "authentik.service"
        "authentik-worker.service"
      ];
    });
    sops.templates."authentik.env".content = ''
      AUTHENTIK_SECRET_KEY=${config.sops.placeholder.authentik-secret-key}
      AUTHENTIK_BOOTSTRAP_PASSWORD=${config.sops.placeholder.authentik-bootstrap-password}
      AUTHENTIK_BOOTSTRAP_EMAIL=jacob@steenblik.ch
      AUTHENTIK_INITIAL_USER_PASSWORD=${config.sops.placeholder.authentik-user-password}
    ''
    + lib.concatMapStrings (name: ''
      AUTHENTIK_CLIENT_${envName name}=${config.sops.placeholder."authentik-client-${name}"}
    '') (lib.attrNames applications.oidc);

    systemd.services = lib.genAttrs [ "authentik" "authentik-worker" "authentik-migrate" ] (_: {
      unitConfig.RequiresMountsFor = [ "/var/lib/private/authentik" ];
    });

    services.nginx.virtualHosts = lib.mkMerge [
      (lib.genAttrs [ "auth.steenblik.ch" "auth.internal.steenblik.ch" ] (_: {
        locations."/" = {
          recommendedProxySettings = false;
          extraConfig = ''
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-Host $host;
            proxy_set_header X-Forwarded-Proto $scheme;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Real-IP $remote_addr;
          '';
        };
      }))
      {
        "auth.steenblik.ch".locations."^~ /if/admin".return = "404";
        "auth.internal.steenblik.ch".locations."= /".return = "302 /if/admin/";
      }
    ];
  };
}
