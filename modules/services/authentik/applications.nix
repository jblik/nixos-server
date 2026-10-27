{ config, lib }:
let
  h = config.host;
  oidc = name: domain: redirects: {
    inherit name domain redirects;
  };
  proxy = domain: { inherit domain; };
in
{
  oidc =
    lib.optionalAttrs h.immich.enable {
      immich = oidc "Photos" "photos.steenblik.ch" [
        "https://photos.steenblik.ch/auth/login"
        "https://photos.steenblik.ch/user-settings"
        "app.immich:///oauth-callback"
      ];
    }
    // lib.optionalAttrs h.paperless.enable {
      paperless = oidc "Documents" "documents.steenblik.ch" [
        "https://documents.steenblik.ch/accounts/oidc/authentik/login/callback/"
      ];
    }
    // lib.optionalAttrs h.forgejo.enable {
      forgejo = oidc "Git" "git.steenblik.ch" [
        "https://git.steenblik.ch/user/oauth2/authentik/callback"
      ];
    }
    // lib.optionalAttrs h.dashboard.enable {
      grafana = oidc "Grafana" "grafana.internal.steenblik.ch" [
        "https://grafana.internal.steenblik.ch/login/generic_oauth"
      ];
    }
    // lib.optionalAttrs h.ai.enable {
      open-webui = oidc "AI" "ai.steenblik.ch" [
        "https://ai.steenblik.ch/oauth/oidc/callback"
      ];
    };

  proxy =
    lib.optionalAttrs h.media.enable (
      lib.genAttrs [
        "media-preview-generator"
        "sonarr"
        "radarr"
        "bazarr"
        "jackett"
        "qbittorrent"
        "tdarr"
        "cleanuparr"
        "pulsarr"
        "maintainerr"
      ] (name: proxy "${name}.internal.steenblik.ch")
    )
    // lib.optionalAttrs h.music-assistant.enable {
      music = proxy "music.internal.steenblik.ch";
      sendspin = proxy "sendspin.internal.steenblik.ch";
    }
    // lib.optionalAttrs h.microbin.enable {
      notes = proxy "notes.steenblik.ch";
    }
    // lib.optionalAttrs h.dashboard.enable {
      server = proxy "server.steenblik.ch";
      server-internal = proxy "server.internal.steenblik.ch";
    }
    // {
      fans = proxy "fans.internal.steenblik.ch";
    };
}
