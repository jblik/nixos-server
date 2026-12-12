{ config, lib, ... }:
let
  cfg = config.host.storage;
  hasDisks = cfg.dataDisks != { };
  enabled = hasDisks && cfg.parityFiles != [ ];

  # SnapRAID wants at least (parity + 1) content files, on different disks.
  # One per data disk satisfies that for any sane parity count.
  derivedContent = map (mnt: "${mnt}/snapraid.content") (lib.attrValues cfg.dataDisks);
in
{
  config = {
    warnings = lib.optional (hasDisks && !enabled) ''
      host.storage.dataDisks is set but host.storage.parityFiles is empty: the
      bulk array has NO parity and a single disk failure loses that disk's data.
    '';

    services.snapraid = lib.mkIf enabled {
      enable = true;
      dataDisks = cfg.dataDisks;
      parityFiles = cfg.parityFiles;
      contentFiles = if cfg.contentFiles == [ ] then derivedContent else cfg.contentFiles;
      exclude = cfg.exclude;

      sync.interval = cfg.syncInterval;
      scrub = {
        interval = cfg.scrubInterval;
        plan = 12;
        olderThan = 10;
      };

      extraConfig = ''
        # Skip hidden files (e.g. in-progress downloads that rename on completion).
        nohidden
        # Checkpoint long syncs so an interrupted run does not start over.
        autosave 500
      '';
    };
  };
}
