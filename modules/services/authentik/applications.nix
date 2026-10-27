{ config, lib }:
let
  h = config.host;
  oidc = name: domain: redirects: {
    inherit name domain redirects;
  };
  proxy = domain: port: { inherit domain port; };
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
      lib.mapAttrs (name: port: proxy "${name}.internal.steenblik.ch" port) {
        media-preview-generator = h.media.mediaPreviewGenerator.port;
        sonarr = h.media.sonarr.port;
        radarr = h.media.radarr.port;
        bazarr = h.media.bazarr.port;
        jackett = h.media.jackett.port;
        qbittorrent = h.media.qbittorrent.port;
        tdarr = h.media.tdarr.port;
        cleanuparr = h.media.cleanuparr.port;
        pulsarr = h.media.pulsarr.port;
        maintainerr = h.media.maintainerr.port;
      }
    )
    // lib.optionalAttrs h.music-assistant.enable {
      music = proxy "music.internal.steenblik.ch" h.music-assistant.ma-port;
      sendspin = proxy "sendspin.internal.steenblik.ch" h.music-assistant.sendspin-port;
    }
    // lib.optionalAttrs h.microbin.enable {
      notes = proxy "notes.steenblik.ch" config.services.microbin.settings.MICROBIN_PORT;
    }
    // lib.optionalAttrs h.dashboard.enable {
      server = proxy "server.steenblik.ch" config.services.server-dashboard.publicPort;
      server-internal = proxy "server.internal.steenblik.ch" config.services.server-dashboard.internalPort;
    }
    // {
      fans = proxy "fans.internal.steenblik.ch" h.fans.port;
    };
}
