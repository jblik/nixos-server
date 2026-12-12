{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.host.storage;
  branches = lib.attrValues cfg.dataDisks;
  enabled = branches != [ ];
in
{
  config = lib.mkIf enabled {
    # Puts mount.fuse.mergerfs on the path the mount units use.
    system.fsPackages = [ pkgs.mergerfs ];
    environment.systemPackages = [ pkgs.mergerfs ];

    # A dead or missing disk must not send the whole box to emergency mode.
    fileSystems =
      lib.genAttrs branches (_: {
        options = [ "nofail" ];
      })
      // {
        ${cfg.bulkMount} = {
          # mergerfs takes its branches as a colon-separated device string.
          device = lib.concatStringsSep ":" branches;
          fsType = "fuse.mergerfs";
          options = cfg.mergerfsOptions ++ [
            # Do not block boot on the union; the branches are mounted first.
            "nofail"
            "x-systemd.device-timeout=5s"
          ];
          # Every branch must be mounted before the union is assembled, otherwise
          # mergerfs happily unions empty mountpoints and services write into the
          # root filesystem instead of the array.
          depends = branches;
        };
      };
  };
}
