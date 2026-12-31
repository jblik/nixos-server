{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.services.paperless) mediaDir;
  domain = "documents.steenblik.ch";
  thumbnails = "${mediaDir}/documents/thumbnails";
  maintenance = import ../maintenance { inherit config lib pkgs; };
  paperlessAiMaintenance = pkgs.writeShellScript "paperless-ai-maintenance-apply" ''
    set -eu
    if [ "$MAINTENANCE_ENABLED" != "true" ] || [ "$MAINTENANCE_ACTIVE" = "true" ]; then
      exec ${pkgs.systemd}/bin/systemctl start --no-block paperless-ai-worker.service
    else
      exec ${pkgs.systemd}/bin/systemctl stop --no-block paperless-ai-worker.service
    fi
  '';
in
{
  config = lib.mkIf config.host.paperless.enable {
    sops.secrets."paperless.env" = { };

    services.paperless = {
      enable = true;
      inherit domain;
      database.createLocally = true;
      configureTika = true;
      environmentFile = config.sops.secrets."paperless.env".path;
      settings = {
        PAPERLESS_APP_TITLE = "Bear Docs";
        PAPERLESS_OCR_LANGUAGE = "eng+deu+ita+fin";
        PAPERLESS_FILENAME_FORMAT = "{{ created }}-{{ correspondent }}-{{ title }}";
        PAPERLESS_TRUSTED_PROXIES = "127.0.0.1";
        PAPERLESS_EMAIL_HOST = "smtp.mail.me.com";
        PAPERLESS_EMAIL_PORT = config.host.networking.smtpPort;
        PAPERLESS_EMAIL_FROM = "noreply@steenblik.ch";
        PAPERLESS_EMAIL_USE_TLS = true;
      }
      // lib.optionalAttrs config.host.ai.enable {
        PAPERLESS_AI_ENABLED = true;
        PAPERLESS_AI_LLM_BACKEND = "ollama";
        PAPERLESS_AI_LLM_ENDPOINT = "http://127.0.0.1:${toString config.host.ai.apiPort}";
        PAPERLESS_AI_LLM_MODEL = config.host.ai.models.chat;
        PAPERLESS_AI_LLM_CONTEXT_SIZE = 196608;
        PAPERLESS_AI_LLM_EMBEDDING_BACKEND = "ollama";
        PAPERLESS_AI_LLM_EMBEDDING_MODEL = config.host.ai.models.embedding;
        PAPERLESS_AI_TASK_QUEUE = "ai";
      };
    };

    # Persist queued AI tasks across reboots while the AI worker is paused outside maintenance.
    services.redis.servers.paperless.appendOnly = lib.mkIf config.host.ai.enable true;

    # Run after the module's migrations, before consumers start accepting documents.
    systemd.services.paperless-scheduler.preStart = lib.mkIf config.host.ai.enable (
      lib.mkAfter ''
        ${lib.getExe config.services.paperless.package} shell < ${./ai_workflow.py}
      ''
    );

    systemd.services.paperless-ai-worker = lib.mkIf config.host.ai.enable {
      description = "Paperless AI Celery Worker";
      wantedBy = lib.optionals (!config.host.maintenance.paperlessAi.enable) [ "multi-user.target" ];
      requires = [
        "paperless-secret-key.service"
        "postgresql.target"
        "redis-paperless.service"
      ];
      wants = [ "ollama.service" ];
      after = [
        "paperless-secret-key.service"
        "paperless-scheduler.service"
        "postgresql.target"
        "redis-paperless.service"
        "ollama.service"
      ];
      unitConfig.RequiresMountsFor = [ thumbnails ];
      environment = builtins.removeAttrs config.systemd.services.paperless-task-queue.environment [
        "PATH"
      ];
      serviceConfig = config.systemd.services.paperless-task-queue.serviceConfig // {
        ExecStart = "${config.services.paperless.package}/bin/celery --app paperless worker --queues ai --concurrency 1 -O fair --hostname ai@%%h --loglevel INFO";
        # Send SIGTERM only to the Celery main process so an in-flight AI task finishes cleanly.
        KillMode = "mixed";
        TimeoutStopSec = "25min";
      };
    };

    systemd.services.paperless-ai-maintenance = lib.mkIf config.host.ai.enable {
      description = "Apply the Paperless AI worker maintenance window";
      wantedBy = [ "multi-user.target" ];
      after = [
        "paperless-scheduler.service"
        "postgresql.target"
        "redis-paperless.service"
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = maintenance.command "paperless-ai" paperlessAiMaintenance;
      };
    };

    # The media dir, originals included, stays on the fast tier: opening or editing a document
    # stats its original, so nothing of Paperless' may sit on the array or it wakes the disks.
    # Without the thumbnails mount Paperless would write into the folder underneath it. The task
    # queue is not bound to the scheduler like web and consumer, so each unit gets it.
    systemd.services.paperless-scheduler.unitConfig.RequiresMountsFor = [ thumbnails ];
    systemd.services.paperless-task-queue.unitConfig.RequiresMountsFor = [ thumbnails ];
    systemd.services.paperless-consumer.unitConfig.RequiresMountsFor = [ thumbnails ];
    systemd.services.paperless-web.unitConfig.RequiresMountsFor = [ thumbnails ];

    services.gotenberg.port = config.host.paperless.gotenbergPort;

    services.nginx.virtualHosts.${domain}.extraConfig = ''
      client_max_body_size 512M;
      proxy_read_timeout 180s;
    '';
  };
}
