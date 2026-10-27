{ config, lib, ... }:
let
  cfg = config.host.authentik;
  applications = (import ./applications.nix { inherit config lib; }).proxy;
  outpost = "http://127.0.0.1:${toString cfg.port}";
in
{
  config = lib.mkIf cfg.enable {
    # A separate hook runs before the firewall's trusted-interface and LAN allowances.
    networking.nftables.tables.authentik-backends = {
      family = "inet";
      content = ''
        chain input {
          type filter hook input priority -10; policy accept;
          iifname != "lo" tcp dport { ${
            lib.concatMapStringsSep ", " (app: toString app.port) (lib.attrValues applications)
          } } drop
        }
      '';
    };

    services.nginx.virtualHosts = lib.mapAttrs' (
      _: app:
      lib.nameValuePair app.domain {
        extraConfig = ''
          proxy_buffers 8 16k;
          proxy_buffer_size 32k;
        '';
        locations = {
          "/".extraConfig = ''
            auth_request /outpost.goauthentik.io/auth/nginx;
            error_page 401 = @authentik_signin;
            auth_request_set $authentik_cookie $upstream_http_set_cookie;
            add_header Set-Cookie $authentik_cookie;
          '';
          "/outpost.goauthentik.io/" = {
            proxyPass = "${outpost}/outpost.goauthentik.io/";
            recommendedProxySettings = false;
            extraConfig = ''
              proxy_set_header Host ${app.domain};
              proxy_set_header X-Forwarded-Host ${app.domain};
              proxy_set_header X-Forwarded-Proto $scheme;
              proxy_set_header X-Forwarded-For $remote_addr;
              proxy_set_header X-Original-URL $scheme://${app.domain}$request_uri;
              proxy_set_header X-Original-URI "";
              proxy_pass_request_body off;
              proxy_set_header Content-Length "";
            '';
          };
          "@authentik_signin".extraConfig = ''
            internal;
            add_header Set-Cookie $authentik_cookie;
            return 302 /outpost.goauthentik.io/start?rd=$scheme://${app.domain}$request_uri;
          '';
        };
      }
    ) applications;
  };
}
