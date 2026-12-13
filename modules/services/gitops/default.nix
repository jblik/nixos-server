{
  config,
  lib,
  pkgs,
  ...
}:
let
  credentials = [
    "forgejo-key:${config.sops.secrets.gitops-ssh-key.path}"
    "forgejo-known-hosts:${config.sops.secrets.gitops-known-hosts.path}"
  ];
  sshConfig = pkgs.writeText "gitops-ssh-config" ''
    Host git.steenblik.ch
      HostName 127.0.0.1
      Port ${toString config.host.forgejo.sshPort}
      User forgejo
      HostKeyAlias [git.steenblik.ch]:${toString config.host.forgejo.sshPort}
      IdentitiesOnly yes
      BatchMode yes
      StrictHostKeyChecking yes
  '';
  ssh = pkgs.writeShellScript "gitops-ssh" ''
    exec ${pkgs.openssh}/bin/ssh -F ${sshConfig} \
      -i "$CREDENTIALS_DIRECTORY/forgejo-key" \
      -o "UserKnownHostsFile=$CREDENTIALS_DIRECTORY/forgejo-known-hosts" "$@"
  '';
  gitAskPass = pkgs.writeShellScript "renovate-git-askpass" ''
    case "$1" in
      "Username for 'https://git.steenblik.ch': ") printf '%s\n' renovate ;;
      "Password for 'https://renovate@git.steenblik.ch': ") cat "$CREDENTIALS_DIRECTORY/SECRET-RENOVATE_TOKEN" ;;
      *) exit 1 ;;
    esac
  '';
  refreshHashes = pkgs.writeShellApplication {
    name = "refresh-source-hashes";
    runtimeInputs = [
      pkgs.nix-update
      pkgs.python3
      config.nix.package
    ];
    text = ''
      python3 ${./refresh-source-hashes.py} "$@"
    '';
  };
in
{
  config = lib.mkIf config.host.forgejo.enable {
    sops.secrets = {
      renovate-token = { };
      renovate-github-token = { };
      renovate-webhook-secret = { };
      gitops-ssh-key = { };
      gitops-known-hosts = { };
    };

    services.renovate = {
      enable = true;
      schedule = "hourly";
      credentials = {
        RENOVATE_TOKEN = config.sops.secrets.renovate-token.path;
        RENOVATE_GITHUB_COM_TOKEN = config.sops.secrets.renovate-github-token.path;
      };
      runtimePackages = [
        config.nix.package
        pkgs.openssh
        refreshHashes
        (pkgs.writeShellApplication {
          name = "refresh-flake-lock";
          runtimeInputs = [ config.nix.package ];
          text = "nix flake lock";
        })
      ];
      environment = {
        GIT_SSH_COMMAND = toString ssh;
        GIT_ASKPASS = toString gitAskPass;
      };
      settings = {
        platform = "forgejo";
        endpoint = "https://git.steenblik.ch/api/v1/";
        repositories = [ "jblik/nixos-server" ];
        autodiscover = false;
        onboarding = false;
        requireConfig = "required";
        binarySource = "global";
        hostRules = [
          {
            matchHost = "git.steenblik.ch";
            allowInternal = true;
          }
          {
            matchHost = "127.0.0.1";
            allowInternal = true;
          }
        ];
        customEnvVariables = {
          GIT_SSH_COMMAND = toString ssh;
          GIT_ASKPASS = toString gitAskPass;
          CREDENTIALS_DIRECTORY = "/run/credentials/renovate.service";
        };
        allowedCommands = [
          "^refresh-flake-lock$"
          "^refresh-source-hashes (ha-zyxel|mass-player-card|meteoswiss-card|meteoswiss|nr7101|sendspin-bt-bridge|vzug|grafana-[0-9]+)$"
        ];
      };
    };

    systemd.services.renovate = {
      after = [
        "forgejo.service"
        "renovate-nixpkgs-datasource.service"
      ];
      wants = [ "renovate-nixpkgs-datasource.service" ];
      unitConfig.ConditionPathExists = [
        config.sops.secrets.renovate-token.path
        config.sops.secrets.renovate-github-token.path
        config.sops.secrets.gitops-ssh-key.path
        config.sops.secrets.gitops-known-hosts.path
      ];
      serviceConfig.LoadCredential = credentials;
    };

    systemd.services.renovate-nixpkgs-datasource = {
      description = "Renovate custom datasource for pinned nixpkgs inputs";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      environment = {
        DATASOURCE_PORT = toString config.host.forgejo.renovateNixpkgsDatasourcePort;
        DATASOURCE_CACHE_DIR = "/var/cache/renovate-nixpkgs-datasource/versions";
        HOME = "/var/cache/renovate-nixpkgs-datasource";
        XDG_CACHE_HOME = "/var/cache/renovate-nixpkgs-datasource/nix";
        PYTHONUNBUFFERED = "1";
      };
      path = [
        config.nix.package
        pkgs.git
      ];
      serviceConfig = {
        DynamicUser = true;
        CacheDirectory = "renovate-nixpkgs-datasource";
        ExecStart = "${lib.getExe pkgs.python3} ${./renovate-nixpkgs-datasource.py}";
        Restart = "always";
        RestartSec = 2;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        CapabilityBoundingSet = "";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
      };
    };

    systemd.services.renovate-webhook = {
      description = "Forgejo webhook listener for Renovate";
      wantedBy = [ "multi-user.target" ];
      after = [ "forgejo.service" ];
      unitConfig.ConditionPathExists = [
        config.sops.secrets.renovate-webhook-secret.path
      ];
      environment = {
        WEBHOOK_PORT = toString config.host.forgejo.renovateWebhookPort;
        PYTHONUNBUFFERED = "1";
      };
      path = [ pkgs.systemd ];
      serviceConfig = {
        ExecStart = "${lib.getExe pkgs.python3} ${./renovate-webhook.py}";
        LoadCredential = [
          "webhook-secret:${config.sops.secrets.renovate-webhook-secret.path}"
        ];
        Restart = "always";
        RestartSec = 2;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        CapabilityBoundingSet = "";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_UNIX"
        ];
      };
    };

    system.autoUpgrade = {
      enable = true;
      flake = "git+ssh://forgejo@git.steenblik.ch:${toString config.host.forgejo.sshPort}/jblik/nixos-server.git?ref=master#nixos-server";
      upgrade = false;
      dates = "*:0/5";
      allowReboot = false;
      flags = [ "--no-write-lock-file" ];
    };

    systemd.services.nixos-upgrade = {
      after = [ "forgejo.service" ];
      unitConfig.ConditionPathExists = [
        config.sops.secrets.gitops-ssh-key.path
        config.sops.secrets.gitops-known-hosts.path
      ];
      environment.GIT_SSH_COMMAND = toString ssh;
      serviceConfig.LoadCredential = credentials;
    };

    systemd.services.vulnix-scan = {
      description = "Daily vulnix CVE scan reported to Forgejo";
      after = [
        "network-online.target"
        "forgejo.service"
      ];
      wants = [ "network-online.target" ];
      unitConfig.ConditionPathExists = [
        config.sops.secrets.renovate-token.path
      ];
      environment = {
        HOME = "/var/cache/vulnix-scan";
        XDG_CACHE_HOME = "/var/cache/vulnix-scan";
        VULNIX_WHITELIST = toString ../../../vulnix-whitelist.toml;
        PYTHONUNBUFFERED = "1";
      };
      path = [
        pkgs.vulnix
        config.nix.package
      ];
      serviceConfig = {
        Type = "oneshot";
        DynamicUser = true;
        CacheDirectory = "vulnix-scan";
        ExecStart = "${lib.getExe pkgs.python3} ${./vulnix-issue.py}";
        LoadCredential = [
          "forgejo-token:${config.sops.secrets.renovate-token.path}"
        ];
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        CapabilityBoundingSet = "";
      };
    };

    systemd.timers.vulnix-scan = {
      description = "Run daily vulnix CVE scan";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "04:00";
        RandomizedDelaySec = "30m";
        Persistent = true;
      };
    };
  };
}
