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
  gitCredentialHelper = pkgs.writeShellScript "renovate-git-credentials" ''
    if [ "$1" = get ]; then
      printf 'username=renovate\npassword=%s\n' "$(cat "$CREDENTIALS_DIRECTORY/SECRET-RENOVATE_TOKEN")"
    fi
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
        GIT_CONFIG_COUNT = "1";
        GIT_CONFIG_KEY_0 = "credential.https://git.steenblik.ch.helper";
        GIT_CONFIG_VALUE_0 = toString gitCredentialHelper;
      };
      settings = {
        platform = "forgejo";
        endpoint = "https://git.steenblik.ch/api/v1/";
        repositories = [ "jblik/nixos-server" ];
        autodiscover = false;
        onboarding = false;
        requireConfig = "required";
        binarySource = "global";
        customEnvVariables = {
          GIT_SSH_COMMAND = toString ssh;
          GIT_CONFIG_COUNT = "1";
          GIT_CONFIG_KEY_0 = "credential.https://git.steenblik.ch.helper";
          GIT_CONFIG_VALUE_0 = toString gitCredentialHelper;
          CREDENTIALS_DIRECTORY = "/run/credentials/renovate.service";
        };
        allowedCommands = [
          "^refresh-flake-lock$"
          "^refresh-source-hashes (nginx|ha-zyxel|mass-player-card|meteoswiss-card|meteoswiss|nr7101|sendspin-bt-bridge|vzug|grafana-[0-9]+)$"
        ];
      };
    };

    systemd.services.renovate = {
      after = [ "forgejo.service" ];
      unitConfig.ConditionPathExists = [
        config.sops.secrets.renovate-token.path
        config.sops.secrets.renovate-github-token.path
        config.sops.secrets.gitops-ssh-key.path
        config.sops.secrets.gitops-known-hosts.path
      ];
      serviceConfig.LoadCredential = credentials;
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
  };
}
