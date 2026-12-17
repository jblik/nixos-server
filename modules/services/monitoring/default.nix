{ config, lib, ... }:
# Alerts on the metrics Prometheus collects (modules/services/dashboard.nix), sent to
# Home Assistant by Alertmanager. Grafana (./grafana.nix) shows them next to the dashboards.
let
  host = config.host;
  storage = host.storage;
  alertmanager = config.services.prometheus.alertmanager;
  webhookIdHass = config.sops.templates."ha-alertmanager-webhook-id-hass".path;
  alertSummary = "{{ trigger.json.alerts | map(attribute='annotations.summary') | select | join('\\n') or trigger.json.commonAnnotations.summary | default('Alert triggered') }}";

  rule = alert: severity: for: expr: summary: {
    inherit alert expr for;
    labels = { inherit severity; };
    annotations = { inherit summary; };
  };

  # The dashboard calls a sensor hot at the same readings (server-dashboard's Readings.fs).
  hot = {
    Cpu = 85;
    Gpu = 85;
    Board = 75;
    Nic = 85;
    Chipset = 90;
    Hdd = 55;
    Ssd = 70;
    Nvme = 75;
  };

  temperature =
    part:
    lib.recursiveUpdate (rule "TemperatureHot" "critical" "5m"
      ''coolercontrol_temperature_celsius{device="${part.device}",sensor="${part.sensor}"} >= ${toString hot.${part.kind}}''
      "${part.name} is at {{ $value | printf \"%.0f\" }} °C"
    ) { labels.part = part.name; };

  mounts = [
    storage.bulkMount
    "/"
    "/boot"
  ]
  ++ lib.attrValues storage.dataDisks;
  mountMatcher = ''mountpoint=~"${lib.concatStringsSep "|" mounts}"'';
  free = "node_filesystem_avail_bytes{${mountMatcher}} / node_filesystem_size_bytes{${mountMatcher}}";

  rules = [
    (rule "TargetDown" "warning" "5m" "up == 0" "Prometheus cannot scrape {{ $labels.job }}")
    (rule "UnitFailed" "warning" "1m" ''node_systemd_unit_state{state="failed"} == 1''
      "{{ $labels.name }} failed"
    )
    (rule "FilesystemAlmostFull" "warning" "15m" "${free} < 0.10"
      "{{ $labels.mountpoint }} has {{ $value | humanizePercentage }} free"
    )
    (rule "FilesystemFull" "critical" "5m" "${free} < 0.05"
      "{{ $labels.mountpoint }} has {{ $value | humanizePercentage }} free"
    )
    (rule "MemoryLow" "warning" "15m"
      "node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes < 0.10"
      "Only {{ $value | humanizePercentage }} of memory is available"
    )
    (rule "OomKill" "warning" "0m" "increase(node_vmstat_oom_kill[10m]) > 0"
      "The kernel killed a process for lack of memory"
    )
    # speedtest.nix runs every six hours.
    (rule "SpeedtestStale" "warning" "0m" "time() - speedtest_timestamp_seconds > 13 * 3600"
      "No speedtest result for {{ $value | humanizeDuration }}"
    )
  ]
  ++ lib.optionals (storage.fastPool != null) [
    (rule "ZfsPoolUnhealthy" "critical" "0m" "zfs_pool_health != 0"
      "ZFS pool {{ $labels.pool }} is not ONLINE"
    )
    # ZFS slows down once a pool is past about 80 %.
    (rule "ZfsPoolAlmostFull" "warning" "15m" "zfs_pool_free_bytes / zfs_pool_size_bytes < 0.20"
      "ZFS pool {{ $labels.pool }} has {{ $value | humanizePercentage }} free"
    )
  ]
  ++ map temperature (lib.attrValues host.sensors);
in
{
  imports = [ ./grafana.nix ];

  config = lib.mkIf host.dashboard.enable {
    services.prometheus.exporters.node.enabledCollectors = [ "systemd" ];

    services.prometheus = {
      rules = [
        (builtins.toJSON {
          groups = [
            {
              name = "server";
              inherit rules;
            }
          ];
        })
      ];
      alertmanagers = [
        { static_configs = [ { targets = [ "127.0.0.1:${toString alertmanager.port}" ]; } ]; }
      ];
    };

    sops.secrets.ha-alertmanager-webhook-id = { };

    sops.templates."ha-alertmanager-webhook-id-hass" = {
      owner = "hass";
      mode = "0400";
      restartUnits = [ "home-assistant.service" ];
      content = config.sops.placeholder.ha-alertmanager-webhook-id;
    };

    sops.templates."alertmanager-webhook.env" = {
      mode = "0400";
      restartUnits = [ "alertmanager.service" ];
      content = "ALERTMANAGER_HA_WEBHOOK_ID=${config.sops.placeholder.ha-alertmanager-webhook-id}";
    };

    services.prometheus.alertmanager = {
      enable = true;
      listenAddress = "127.0.0.1";
      environmentFile = config.sops.templates."alertmanager-webhook.env".path;
      configuration = {
        route = {
          receiver = "home-assistant";
          group_by = [ "alertname" ];
          repeat_interval = "15m";
        };
        receivers = [
          {
            name = "home-assistant";
            webhook_configs = [
              {
                url = "http://127.0.0.1:${toString host.home-assistant.port}/api/webhook/$ALERTMANAGER_HA_WEBHOOK_ID";
                send_resolved = true;
              }
            ];
          }
        ];
      };
    };

    services.home-assistant.config."automation alertmanager" = [
      {
        id = "alertmanager_notify_dumbo";
        alias = "Alertmanager: notify Dumbo";
        mode = "queued";
        triggers = [
          {
            trigger = "webhook";
            webhook_id = "!include ${webhookIdHass}";
            allowed_methods = [ "POST" ];
            local_only = true;
          }
        ];
        actions = [
          {
            "if" = [
              {
                condition = "template";
                value_template = "{{ trigger.json.status == 'resolved' }}";
              }
            ];
            "then" = [
              {
                action = "notify.mobile_app_dumbo";
                data = {
                  message = "clear_notification";
                  data.tag = "alertmanager-{{ trigger.json.groupLabels.alertname | default('server') }}";
                };
              }
              {
                action = "notify.mobile_app_dumbo";
                data = {
                  title = "✅ Resolved: {{ trigger.json.groupLabels.alertname | default('Server') }}";
                  message = alertSummary;
                  data = {
                    tag = "alertmanager-resolved-{{ trigger.json.groupLabels.alertname | default('server') }}";
                    group = "alertmanager";
                    push.interruption-level = "active";
                  };
                };
              }
            ];
            "else" = [
              {
                action = "notify.mobile_app_dumbo";
                data = {
                  title = "Alert: {{ trigger.json.groupLabels.alertname | default('Server') }}";
                  message = alertSummary;
                  data = {
                    tag = "alertmanager-{{ trigger.json.groupLabels.alertname | default('server') }}";
                    live_update = true;
                    notification_icon = "mdi:alert";
                  };
                };
              }
            ];
          }
        ];
      }
    ];
  };
}
