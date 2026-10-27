{
  config,
  lib,
  ...
}:
{
  config = lib.mkIf config.host.media.enable {
    services.sonarr = {
      enable = true;
      group = "users";
      settings = {
        server.port = config.host.media.sonarr.port;
      }
      // lib.optionalAttrs config.host.authentik.enable {
        server.bindaddress = "127.0.0.1";
        auth.method = "External";
      };
    };
    services.radarr = {
      enable = true;
      group = "users";
      settings = {
        server.port = config.host.media.radarr.port;
      }
      // lib.optionalAttrs config.host.authentik.enable {
        server.bindaddress = "127.0.0.1";
        auth.method = "External";
      };
    };
    services.bazarr = {
      enable = true;
      group = "users";
      listenPort = config.host.media.bazarr.port;
    };
    services.jackett = {
      enable = true;
      port = config.host.media.jackett.port;
    };
    services.flaresolverr = {
      enable = true;
      port = config.host.media.flaresolverr.port;
    };

    # Not a StateDirectory, so nothing else stops Jackett from running without its dataset.
    systemd.services.jackett.unitConfig.RequiresMountsFor = [ config.services.jackett.dataDir ];
  };
}
