{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.host.minecraft;
  dataDir = "/var/lib/minecraft";
  dataset = "${config.host.storage.fastPool}/minecraft";
  mountUnit = "var-lib-minecraft.mount";
  geyserConfig = (pkgs.formats.yaml { }).generate "geyser-config.yml" {
    config-version = 12;
    bedrock = {
      address = "0.0.0.0";
      port = cfg.bedrockPort;
      transport = "nethernet";
      signaling.mode = "builtin";
    };
    java.auth-type = "floodgate";
  };
in
{
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion =
          config.host.storage.fastPool != null
          && config.host.storage.fastDatasets.snapshot.minecraft or null == dataDir;
        message = "Minecraft requires its snapshotted fast/minecraft dataset at /var/lib/minecraft.";
      }
    ];

    services.minecraft-server = {
      enable = true;
      package = pkgs.papermc;
      inherit dataDir;
      declarative = true;
      jvmOpts = "-Xms4G -Xmx4G";
      serverProperties = {
        server-port = cfg.javaPort;
        online-mode = true;
        enable-rcon = lib.mkDefault false;
        motd = lib.mkDefault "Steenblik Minecraft";
      };
    };

    networking.firewall = {
      allowedTCPPorts = [
        cfg.javaPort
        cfg.bedrockPort
      ];
      allowedUDPPorts = [ cfg.bedrockPort ];
    };
    services.cloudflare-dyndns.domains = [ "minecraft.steenblik.ch" ];

    systemd.services.minecraft-server = {
      # Geyser extracts its WebRTC JNI library at runtime, outside Nix's RPATH patching.
      environment.LD_LIBRARY_PATH = lib.makeLibraryPath [
        pkgs.openssl
      ];
      bindsTo = [ mountUnit ];
      after = [ mountUnit ];
      unitConfig.RequiresMountsFor = [ dataDir ];
      # nofail mounts can leave an ordinary directory behind; check before any state is written.
      preStart = lib.mkMerge [
        (lib.mkBefore ''
          ${pkgs.util-linux}/bin/findmnt --mountpoint ${dataDir} --source ${dataset} --types zfs --noheadings > /dev/null
          rconPasswordProperty=""
          managementSecretProperty=""
          if [ -f server.properties ]; then
            rconPasswordProperty="$(${pkgs.gnused}/bin/sed -n '/^rcon\.password=/p' server.properties)"
            managementSecretProperty="$(${pkgs.gnused}/bin/sed -n '/^management-server-secret=/p' server.properties)"
          fi
          mkdir -p plugins/Geyser-Spigot/extensions
          ln -sfn ${pkgs.viaversion}/share/java/viaversion.jar plugins/ViaVersion.jar
          ln -sfn ${pkgs.viabackwards}/share/java/viabackwards.jar plugins/ViaBackwards.jar
          ln -sfn ${pkgs.geyser}/share/java/geyser.jar plugins/Geyser-Spigot.jar
          ln -sfn ${pkgs.floodgate}/share/java/floodgate.jar plugins/floodgate.jar
          ln -sfn ${pkgs.geyser-extras}/share/java/geyser-extras.jar plugins/Geyser-Spigot/extensions/GeyserExtras-Extension.jar
          if [ ! -f plugins/Geyser-Spigot/config.yml ]; then
            cp ${geyserConfig} plugins/Geyser-Spigot/config.yml
            chmod u+w plugins/Geyser-Spigot/config.yml
          fi
          ${pkgs.gnused}/bin/sed -i -E '/^bedrock:/,/^[^ #]/ {
            s/^([[:space:]]+port:).*/\1 ${toString cfg.bedrockPort}/
            s/^([[:space:]]+webrtc-port:).*/\1 0/
            s/^([[:space:]]+clone-remote-port:).*/\1 false/
            s/^([[:space:]]+transport:).*/\1 nethernet/
          }' plugins/Geyser-Spigot/config.yml
        '')
        # Imported server credentials stay on disk rather than entering the Nix store.
        (lib.mkAfter ''
          if [ -n "$rconPasswordProperty" ]; then
            printf '%s\n' "$rconPasswordProperty" >> server.properties
          fi
          if [ -n "$managementSecretProperty" ]; then
            printf '%s\n' "$managementSecretProperty" >> server.properties
          fi
        '')
      ];
      serviceConfig.TimeoutStopSec = 180;
    };
  };
}
