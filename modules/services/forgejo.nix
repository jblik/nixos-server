{
  config,
  lib,
  pkgs,
  ...
}:
let
  domain = "git.steenblik.ch";
  sshPort = config.host.forgejo.sshPort;
  maintenance = import ./maintenance { inherit config lib pkgs; };
  forgejoRunnerMaintenance = pkgs.writeShellScript "forgejo-runner-host-maintenance-apply" ''
    set -eu
    if [ "$MAINTENANCE_ENABLED" != "true" ] || [ "$MAINTENANCE_ACTIVE" = "true" ]; then
      exec ${pkgs.systemd}/bin/systemctl start --no-block forgejo-runner-host.service
    else
      exec ${pkgs.systemd}/bin/systemctl stop --no-block forgejo-runner-host.service
    fi
  '';
  runnerLabel = "docker:docker://ghcr.io/catthehacker/ubuntu:act-26.04";
  runnerConfig = (pkgs.formats.yaml { }).generate "forgejo-runner.yaml" {
    runner.capacity = 1;
    container = {
      docker_host = "-";
      # Docker-in-Docker services need privileged containers.
      privileged = true;
    };
  };
  hostSshConfig = pkgs.writeText "forgejo-host-runner-ssh-config" ''
    Host ${domain}
      HostName 127.0.0.1
      Port ${toString sshPort}
      User forgejo
      HostKeyAlias [${domain}]:${toString sshPort}
      IdentitiesOnly yes
      BatchMode yes
      StrictHostKeyChecking yes
  '';
  hostSsh = pkgs.writeShellScript "forgejo-host-runner-ssh" ''
    creds="''${CREDENTIALS_DIRECTORY:-/run/credentials/forgejo-runner-host.service}"
    exec ${pkgs.openssh}/bin/ssh -F ${hostSshConfig} \
      -i "$creds/forgejo-key" \
      -o "UserKnownHostsFile=$creds/forgejo-known-hosts" "$@"
  '';
  hostRunnerConfig = pkgs.writeText "forgejo-host-runner.yaml" ''
    runner:
      capacity: 1
      shutdown_timeout: 3h
      labels:
        - "nixos:host"
      envs:
        GIT_SSH_COMMAND: ${hostSsh}
  '';
in
{
  config = lib.mkIf config.host.forgejo.enable {
    sops.secrets."forgejo-runner.env" = {
      restartUnits = [ "forgejo-runner-docker.service" ];
    };
    sops.secrets."host-runner.env" = {
      restartUnits = [ "forgejo-runner-host.service" ];
    };

    sops.secrets.forgejo-smtp-username = {
      key = "apple-username";
      owner = config.services.forgejo.user;
    };
    sops.secrets.forgejo-smtp-password = {
      key = "apple-token";
      owner = config.services.forgejo.user;
    };

    services.forgejo = {
      enable = true;
      secrets.mailer = {
        USER = config.sops.secrets.forgejo-smtp-username.path;
        PASSWD = config.sops.secrets.forgejo-smtp-password.path;
      };
      settings = {
        server = {
          DOMAIN = domain;
          ROOT_URL = "https://${domain}/";
          HTTP_ADDR = "127.0.0.1";
          HTTP_PORT = config.host.forgejo.port;
          START_SSH_SERVER = true;
          SSH_PORT = sshPort;
          SSH_LISTEN_PORT = sshPort;
        };
        repository.DEFAULT_BRANCH = "master";
        service = {
          DISABLE_REGISTRATION = true;
          ENABLE_NOTIFY_MAIL = true;
        };
        mailer = {
          ENABLED = true;
          PROTOCOL = "smtp+starttls";
          SMTP_ADDR = "smtp.mail.me.com";
          SMTP_PORT = config.host.networking.smtpPort;
          FROM = "noreply@steenblik.ch";
        };
        session.COOKIE_SECURE = true;
        actions.ENABLED = true;
        webhook.ALLOWED_HOST_LIST = "loopback";
      };
    };

    virtualisation.podman.enable = true;

    systemd.services.forgejo-runner-docker = {
      description = "Forgejo Actions Runner";
      wantedBy = [ "multi-user.target" ];
      wants = [
        "network-online.target"
        "forgejo.service"
        "podman.socket"
      ];
      after = [
        "network-online.target"
        "forgejo.service"
        "podman.socket"
      ];
      environment = {
        DOCKER_HOST = "unix:///run/podman/podman.sock";
        HOME = "/var/lib/forgejo-runner";
      };
      serviceConfig = {
        DynamicUser = true;
        User = "forgejo-runner";
        SupplementaryGroups = [ "podman" ];
        StateDirectory = "forgejo-runner";
        RuntimeDirectory = "forgejo-runner";
        RuntimeDirectoryMode = "0700";
        WorkingDirectory = "/var/lib/forgejo-runner";
        EnvironmentFile = config.sops.secrets."forgejo-runner.env".path;
        Restart = "always";
        RestartSec = 2;
        ExecStart = pkgs.writeShellScript "forgejo-runner-start" ''
          umask 077
          printf '%s' "$TOKEN" > "$RUNTIME_DIRECTORY/token"
          unset TOKEN
          exec ${lib.getExe pkgs.forgejo-runner} daemon \
            --config ${runnerConfig} \
            --url https://${domain}/ \
            --uuid "1488a82f-9e17-4c9e-95b2-12a46c03ae4e" \
            --token-url "file:$RUNTIME_DIRECTORY/token" \
            --label ${lib.escapeShellArg runnerLabel}
        '';
      };
    };

    systemd.services.forgejo-runner-host = {
      description = "Forgejo Actions Host Runner";
      wantedBy = lib.optionals (!config.host.maintenance.forgejoRunner.enable) [ "multi-user.target" ];
      wants = [
        "network-online.target"
        "forgejo.service"
      ];
      after = [
        "network-online.target"
        "forgejo.service"
      ];
      path = [
        config.nix.package
        pkgs.bash
        pkgs.coreutils
        pkgs.curl
        pkgs.git
        pkgs.nodejs
        pkgs.openssh
        pkgs.python3
        pkgs.vulnix
      ];
      environment = {
        # DynamicUser symlinks /var/lib/<dir> to /var/lib/private/<dir>; using the
        # canonical path keeps git's includeIf.gitdir matching actions/checkout@v7.
        HOME = "/var/lib/private/forgejo-runner-host";
        GIT_SSH_COMMAND = toString hostSsh;
      };
      serviceConfig = {
        DynamicUser = true;
        User = "forgejo-runner-host";
        StateDirectory = "forgejo-runner-host";
        RuntimeDirectory = "forgejo-runner-host";
        RuntimeDirectoryMode = "0700";
        WorkingDirectory = "/var/lib/private/forgejo-runner-host";
        LoadCredential = [
          "runner-config:${config.sops.secrets."host-runner.env".path}"
          "forgejo-key:${config.sops.secrets.gitops-ssh-key.path}"
          "forgejo-known-hosts:${config.sops.secrets.gitops-known-hosts.path}"
        ];
        # Send SIGTERM only to the runner daemon so in-flight job subprocesses can finish.
        KillMode = "mixed";
        TimeoutStopSec = "3h 5m";
        Restart = "always";
        RestartSec = 2;
        ExecStart = pkgs.writeShellScript "forgejo-runner-host-start" ''
          umask 077
          {
            cat "$CREDENTIALS_DIRECTORY/runner-config"
            printf '\n'
            cat ${hostRunnerConfig}
          } > "$RUNTIME_DIRECTORY/config.yaml"
          exec ${lib.getExe pkgs.forgejo-runner} daemon --config "$RUNTIME_DIRECTORY/config.yaml"
        '';
      };
    };

    systemd.services.forgejo-runner-host-maintenance = {
      description = "Apply the Forgejo host runner maintenance window";
      wantedBy = [ "multi-user.target" ];
      after = [
        "network-online.target"
        "forgejo.service"
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = maintenance.command "forgejo-runner" forgejoRunnerMaintenance;
      };
    };

    networking.firewall.allowedTCPPorts = [ sshPort ];

    environment.systemPackages = [ config.services.forgejo.package ];

    # Otherwise it can run before the dataset is mounted and write a fresh secret_key underneath.
    systemd.services.forgejo-secrets.unitConfig.RequiresMountsFor = [
      config.services.forgejo.customDir
    ];

    services.nginx.virtualHosts.${domain}.extraConfig = ''
      client_max_body_size 512M;
    '';
  };
}
