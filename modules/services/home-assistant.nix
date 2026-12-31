{
  config,
  lib,
  pkgs,
  ...
}:
let
  routes = [
    {
      id = "sophie_work";
      name = "Sophie Work";
      calendar = "calendar.sophie";
      match = "work";
      travelMinutes = 20;
    }
    {
      id = "jacob_work";
      name = "Jacob Work";
      calendar = "calendar.jacob";
      match = "work";
      travelMinutes = 60;
    }
    {
      id = "jacob_uni";
      name = "Jacob Uni";
      calendar = "calendar.jacob";
      match = "uni";
      travelMinutes = 60;
    }
  ];
in
{
  imports = [
    ./home-assistant/server-power.nix
    ./maintenance/home-assistant.nix
  ];

  config = lib.mkIf config.host.home-assistant.enable {
    sops.secrets.apple-username = {
      owner = "hass";
      restartUnits = [ "home-assistant.service" ];
    };
    sops.secrets.apple-token = {
      owner = "hass";
      restartUnits = [ "home-assistant.service" ];
    };

    services.matter-server = {
      enable = true;
      extraArgs.listen-address = "127.0.0.1";
    };

    systemd.services.home-assistant.preStart = ''
      browser_mod_store="${config.services.home-assistant.configDir}/.storage/browser_mod.storage"
      if [ -f "$browser_mod_store" ]; then
        ${pkgs.jq}/bin/jq --arg browser browser_mod_ffea8a29_c9455451 '
          if .data.browsers[$browser].registered == true then
            .data.browsers[$browser].settings.hideInteractIcon = true
          else . end
        ' "$browser_mod_store" > "$browser_mod_store.tmp"
        mv "$browser_mod_store.tmp" "$browser_mod_store"
      fi
    '';

    services.home-assistant = {
      enable = true;
      customComponents = with pkgs.home-assistant-custom-components; [
        browser-mod
        flightradar24
        ha-zyxel
        mass-queue
        meteoswiss
        roborock_custom_map
        uix
        vzug
      ];
      customLovelaceModules = with pkgs.home-assistant-custom-lovelace-modules; [
        atomic-calendar-revive
        button-card
        flightradar24
        kiosk-mode
        mass-player-card
        meteoswiss-card
        mushroom
        xiaomi-vacuum-map-card
      ];
      extraComponents = [
        "androidtv_remote"
        "apple_tv"
        "caldav"
        "co2signal"
        "default_config"
        "derivative"
        "google_translate"
        "homekit_controller"
        "hue"
        "hue_ble"
        "ibeacon"
        "kegtron"
        "local_calendar"
        "matter"
        "ollama"
        "plex"
        "roborock"
        "swiss_public_transport"
        "switchbot"
        "xiaomi_ble"
      ];
      config = {
        default_config = { };
        recorder.exclude = {
          entity_globs = [
            "sensor.flightradar24_*"
            "sensor.station_*"
          ]
          ++ map (route: "sensor.${route.id}_*") routes;
        };
        automation = "!include automations.yaml";
        scene = "!include scenes.yaml";
        sensor = lib.concatMap (
          counter:
          map
            (
              direction:
              let
                suffix = if counter == 1 then "" else "_${toString counter}";
              in
              {
                platform = "derivative";
                source = "sensor.devices_router_zyxel_bytes_${direction}${suffix}";
                name = "Zyxel counter ${toString counter} ${direction} rate";
                unique_id = "zyxel_counter_${toString counter}_${direction}_rate";
                unit_time = "s";
                round = 3;
                max_sub_interval = "00:01:00";
              }
            )
            [
              "received"
              "sent"
            ]
        ) (lib.range 1 5);
        template = map (route: {
          triggers = [
            {
              trigger = "time_pattern";
              minutes = "/1";
            }
            {
              trigger = "homeassistant";
              event = "start";
            }
          ];
          conditions = [
            {
              condition = "template";
              value_template = "{{ states('${route.calendar}') in ['on', 'off'] }}";
            }
          ];
          actions = [
            {
              action = "calendar.get_events";
              target.entity_id = route.calendar;
              data.duration.hours = 3;
              response_variable = "agenda";
            }
            {
              variables.event_start = ''
                {% set ns = namespace(start=none, timestamp=none) %}
                {% for event in agenda['${route.calendar}']['events'] %}
                  {% set start = as_timestamp(event.start) %}
                  {% if event.start | length > 10
                      and '${route.match}' in event.summary | lower
                      and as_timestamp(now()) < start <= as_timestamp(now()) + 10800
                      and (ns.timestamp is none or start < ns.timestamp) %}
                    {% set ns.start = event.start %}
                    {% set ns.timestamp = start %}
                  {% endif %}
                {% endfor %}
                {{ ns.start }}
              '';
            }
          ];
          binary_sensor = [
            {
              name = "${route.name} commute";
              unique_id = "${route.id}_commute";
              default_entity_id = "binary_sensor.${route.id}_commute";
              state = "{{ 0 < as_timestamp(event_start | default(none), 0) - as_timestamp(now()) <= 10800 }}";
              attributes = {
                event_start = "{{ event_start | default(none) }}";
                leave_by = "{% set start = as_datetime(event_start | default(none), none) %}{{ (start - timedelta(minutes=${toString route.travelMinutes})).isoformat() if start is not none else none }}";
              };
            }
          ];
        }) routes;
        "automation commute" = map (route: {
          id = "${route.id}_commute_poll";
          alias = "${route.name}: refresh commute before event";
          triggers = [
            {
              trigger = "time_pattern";
              minutes = "/10";
            }
            {
              trigger = "state";
              entity_id = "binary_sensor.${route.id}_commute";
              to = "on";
            }
          ];
          conditions = [
            {
              condition = "state";
              entity_id = "binary_sensor.${route.id}_commute";
              state = "on";
            }
            {
              condition = "template";
              value_template = "{{ 0 < as_timestamp(state_attr('binary_sensor.${route.id}_commute', 'event_start'), 0) - as_timestamp(now()) <= 10800 }}";
            }
            {
              condition = "template";
              value_template = "{{ as_timestamp(now()) - as_timestamp(this.attributes.last_triggered, 0) >= 540 }}";
            }
          ];
          actions = [
            {
              action = "homeassistant.update_entity";
              target.entity_id = "sensor.${route.id}_departure";
            }
          ];
        }) routes;
        "automation station departures" = [
          {
            id = "station_departures_poll";
            alias = "Station: refresh departures";
            triggers = [
              {
                trigger = "time_pattern";
                minutes = "/2";
              }
              {
                trigger = "homeassistant";
                event = "start";
              }
            ];
            actions = [
              {
                action = "homeassistant.update_entity";
                target.entity_id = "sensor.station_departure";
              }
            ];
          }
        ];
        input_boolean = {
          chromebook_dashboard_mode = {
            name = "Chromebook dashboard mode";
            icon = "mdi:monitor-dashboard";
            initial = true;
          };
          rocky_vacuumed_living_room = {
            name = "Rocky vacuumed living room today";
            icon = "mdi:sofa";
          };
          rocky_vacuumed_bedroom = {
            name = "Rocky vacuumed bedroom today";
            icon = "mdi:bed";
          };
          rocky_vacuumed_bathroom = {
            name = "Rocky vacuumed bathroom today";
            icon = "mdi:toilet";
          };
          rocky_mopped_living_room = {
            name = "Rocky mopped living room today";
            icon = "mdi:sofa";
          };
          rocky_mopped_bedroom = {
            name = "Rocky mopped bedroom today";
            icon = "mdi:bed";
          };
          rocky_mopped_bathroom = {
            name = "Rocky mopped bathroom today";
            icon = "mdi:toilet";
          };
        };
        input_datetime = {
          rocky_last_cleaned_living_room = {
            name = "Rocky last cleaned living room";
            has_date = true;
            has_time = true;
          };
          rocky_last_cleaned_bedroom = {
            name = "Rocky last cleaned bedroom";
            has_date = true;
            has_time = true;
          };
          rocky_last_cleaned_bathroom = {
            name = "Rocky last cleaned bathroom";
            has_date = true;
            has_time = true;
          };
        };
        input_text.rocky_last_clean_mode = {
          name = "Rocky last clean mode";
          max = 32;
        };
        "automation chromebook" = [
          {
            id = "chromebook_wake_when_room_is_bright";
            alias = "Chromebook: wake when room is bright";
            triggers = [
              {
                trigger = "numeric_state";
                entity_id = "sensor.chromebook_tablet_light_sensor";
                above = 15;
                "for" = "00:00:02";
              }
              {
                trigger = "state";
                entity_id = "light.monkey";
                to = "on";
              }
              {
                trigger = "homeassistant";
                event = "start";
              }
            ];
            conditions = [
              {
                condition = "state";
                entity_id = "input_boolean.chromebook_dashboard_mode";
                state = "on";
              }
              {
                condition = "template";
                value_template = "{{ is_state('device_tracker.not_connected', 'home') or is_state('device_tracker.dumbo', 'home') }}";
              }
              {
                condition = "or";
                conditions = [
                  {
                    condition = "state";
                    entity_id = "light.monkey";
                    state = "on";
                  }
                  {
                    condition = "numeric_state";
                    entity_id = "sensor.chromebook_tablet_light_sensor";
                    above = 15;
                  }
                ];
              }
            ];
            actions = [ { action = "script.chromebook_wake"; } ];
          }
          {
            id = "chromebook_sleep_when_room_is_dark";
            alias = "Chromebook: sleep when away or room is dark";
            triggers = [
              {
                trigger = "numeric_state";
                entity_id = "sensor.chromebook_tablet_light_sensor";
                below = 10;
                "for" = "00:00:10";
              }
              {
                trigger = "state";
                entity_id = "light.monkey";
                to = "off";
              }
              {
                trigger = "template";
                value_template = "{{ not is_state('device_tracker.not_connected', 'home') and not is_state('device_tracker.dumbo', 'home') }}";
              }
              {
                trigger = "homeassistant";
                event = "start";
              }
            ];
            conditions = [
              {
                condition = "state";
                entity_id = "input_boolean.chromebook_dashboard_mode";
                state = "on";
              }
              {
                condition = "or";
                conditions = [
                  {
                    condition = "template";
                    value_template = "{{ not is_state('device_tracker.not_connected', 'home') and not is_state('device_tracker.dumbo', 'home') }}";
                  }
                  {
                    condition = "and";
                    conditions = [
                      {
                        condition = "not";
                        conditions = [
                          {
                            condition = "state";
                            entity_id = "light.monkey";
                            state = "on";
                          }
                        ];
                      }
                      {
                        condition = "numeric_state";
                        entity_id = "sensor.chromebook_tablet_light_sensor";
                        below = 10;
                      }
                    ];
                  }
                ];
              }
            ];
            actions = [ { action = "script.chromebook_sleep"; } ];
          }
          {
            id = "chromebook_restore_dashboard";
            alias = "Chromebook: restore dashboard";
            triggers = [
              {
                trigger = "state";
                entity_id = "sensor.chromebook_tablet_last_used_app";
                "for" = "00:00:15";
              }
              {
                trigger = "time_pattern";
                minutes = "/1";
              }
              {
                trigger = "state";
                entity_id = "input_boolean.chromebook_dashboard_mode";
                to = "on";
              }
            ];
            conditions = [
              {
                condition = "state";
                entity_id = "input_boolean.chromebook_dashboard_mode";
                state = "on";
              }
              {
                condition = "template";
                value_template = "{{ is_state('device_tracker.not_connected', 'home') or is_state('device_tracker.dumbo', 'home') }}";
              }
              {
                condition = "or";
                conditions = [
                  {
                    condition = "state";
                    entity_id = "light.monkey";
                    state = "on";
                  }
                  {
                    condition = "numeric_state";
                    entity_id = "sensor.chromebook_tablet_light_sensor";
                    above = 15;
                  }
                ];
              }
              {
                condition = "template";
                value_template = "{{ is_state('binary_sensor.chromebook_tablet_interactive', 'off') or states('sensor.chromebook_tablet_last_used_app') not in ['unknown', 'unavailable', 'io.homeassistant.companion.android'] }}";
              }
            ];
            actions = [ { action = "script.chromebook_wake"; } ];
          }
        ];
        "automation rocky" = [
          {
            id = "rocky_track_clean_mode";
            alias = "Rocky: track clean mode";
            triggers = [
              {
                trigger = "state";
                entity_id = "select.living_room_rocky_cleaning_mode";
                to = [
                  "vacuum"
                  "mop"
                  "vac_and_mop"
                ];
                "for" = "00:00:30";
              }
              {
                trigger = "state";
                entity_id = "binary_sensor.rocky_cleaning";
                to = "on";
              }
              {
                trigger = "state";
                entity_id = "sensor.rocky_status";
                to = [
                  "cleaning"
                  "segment_cleaning"
                  "zoned_cleaning"
                  "robot_status_mopping"
                  "clean_mop_cleaning"
                  "clean_mop_mopping"
                  "segment_mopping"
                  "segment_clean_mop_cleaning"
                  "segment_clean_mop_mopping"
                  "zoned_mopping"
                  "zoned_clean_mop_cleaning"
                  "zoned_clean_mop_mopping"
                ];
              }
            ];
            conditions = [
              {
                condition = "template";
                value_template = "{{ states('sensor.rocky_status') in ['cleaning', 'segment_cleaning', 'zoned_cleaning', 'robot_status_mopping', 'clean_mop_cleaning', 'clean_mop_mopping', 'segment_mopping', 'segment_clean_mop_cleaning', 'segment_clean_mop_mopping', 'zoned_mopping', 'zoned_clean_mop_cleaning', 'zoned_clean_mop_mopping'] }}";
              }
              {
                condition = "template";
                value_template = "{{ states('select.living_room_rocky_cleaning_mode') in ['vacuum', 'mop', 'vac_and_mop'] }}";
              }
            ];
            actions = [
              {
                action = "input_text.set_value";
                target.entity_id = "input_text.rocky_last_clean_mode";
                data.value = "{{ states('select.living_room_rocky_cleaning_mode') }}";
              }
            ];
          }
          {
            id = "rocky_track_cleaned_rooms";
            alias = "Rocky: track cleaned rooms";
            triggers = [
              {
                id = "room_changed";
                trigger = "state";
                entity_id = "sensor.rocky_current_room";
                from = [
                  "Living room"
                  "Bedroom"
                  "Bathroom"
                ];
              }
              {
                id = "run_finished";
                trigger = "state";
                entity_id = "sensor.rocky_status";
                from = [
                  "cleaning"
                  "segment_cleaning"
                  "zoned_cleaning"
                  "robot_status_mopping"
                  "clean_mop_cleaning"
                  "clean_mop_mopping"
                  "segment_mopping"
                  "segment_clean_mop_cleaning"
                  "segment_clean_mop_mopping"
                  "zoned_mopping"
                  "zoned_clean_mop_cleaning"
                  "zoned_clean_mop_mopping"
                ];
                to = "returning_home";
              }
            ];
            conditions = [
              {
                condition = "state";
                entity_id = "sensor.rocky_vacuum_error";
                state = "none";
              }
              {
                condition = "template";
                value_template = "{{ now() - states.binary_sensor.rocky_cleaning.last_changed >= timedelta(minutes=2) }}";
              }
              {
                condition = "or";
                conditions = [
                  {
                    condition = "and";
                    conditions = [
                      {
                        condition = "trigger";
                        id = "room_changed";
                      }
                      {
                        condition = "state";
                        entity_id = "binary_sensor.rocky_cleaning";
                        state = "on";
                      }
                      {
                        condition = "template";
                        value_template = "{{ states('sensor.rocky_status') in ['cleaning', 'segment_cleaning', 'zoned_cleaning', 'robot_status_mopping', 'clean_mop_cleaning', 'clean_mop_mopping', 'segment_mopping', 'segment_clean_mop_cleaning', 'segment_clean_mop_mopping', 'zoned_mopping', 'zoned_clean_mop_cleaning', 'zoned_clean_mop_mopping'] }}";
                      }
                      {
                        condition = "template";
                        value_template = "{{ trigger.to_state.state not in ['unknown', 'unavailable'] }}";
                      }
                      {
                        condition = "template";
                        value_template = "{{ now() - trigger.from_state.last_changed >= timedelta(minutes=2) }}";
                      }
                    ];
                  }
                  {
                    condition = "and";
                    conditions = [
                      {
                        condition = "trigger";
                        id = "run_finished";
                      }
                      {
                        condition = "template";
                        value_template = "{{ states('sensor.rocky_current_room') in ['Living room', 'Bedroom', 'Bathroom'] }}";
                      }
                      {
                        condition = "template";
                        value_template = "{{ now() - states.sensor.rocky_current_room.last_changed >= timedelta(minutes=2) }}";
                      }
                      {
                        condition = "template";
                        value_template = "{{ state_attr('automation.lights_on_when_home', 'last_triggered') is none or now() - state_attr('automation.lights_on_when_home', 'last_triggered') >= timedelta(minutes=2) }}";
                      }
                    ];
                  }
                ];
              }
            ];
            actions = [
              {
                variables = {
                  completed_room = "{{ trigger.from_state.state if trigger.id == 'room_changed' else states('sensor.rocky_current_room') }}";
                  # Prefer tracked mode because Roborock can reset cleaning_mode right before returning_home.
                  clean_mode = "{{ states('input_text.rocky_last_clean_mode') if states('input_text.rocky_last_clean_mode') in ['vacuum', 'mop', 'vac_and_mop'] else states('select.living_room_rocky_cleaning_mode') }}";
                };
              }
              {
                "if" = [
                  {
                    condition = "template";
                    value_template = "{{ clean_mode in ['vacuum', 'vac_and_mop'] }}";
                  }
                ];
                "then" = [
                  {
                    action = "input_boolean.turn_on";
                    target.entity_id = ''
                      {% set room_map = {
                        'Living room': 'input_boolean.rocky_vacuumed_living_room',
                        'Bedroom': 'input_boolean.rocky_vacuumed_bedroom',
                        'Bathroom': 'input_boolean.rocky_vacuumed_bathroom',
                      } %}
                      {{ room_map[completed_room] }}
                    '';
                  }
                ];
              }
              {
                "if" = [
                  {
                    condition = "template";
                    value_template = "{{ clean_mode in ['mop', 'vac_and_mop'] }}";
                  }
                ];
                "then" = [
                  {
                    action = "input_boolean.turn_on";
                    target.entity_id = ''
                      {% set room_map = {
                        'Living room': 'input_boolean.rocky_mopped_living_room',
                        'Bedroom': 'input_boolean.rocky_mopped_bedroom',
                        'Bathroom': 'input_boolean.rocky_mopped_bathroom',
                      } %}
                      {{ room_map[completed_room] }}
                    '';
                  }
                ];
              }
              {
                action = "input_datetime.set_datetime";
                target.entity_id = ''
                  {% set room_map = {
                    'Living room': 'input_datetime.rocky_last_cleaned_living_room',
                    'Bedroom': 'input_datetime.rocky_last_cleaned_bedroom',
                    'Bathroom': 'input_datetime.rocky_last_cleaned_bathroom',
                  } %}
                  {{ room_map[completed_room] }}
                '';
                data.datetime = "{{ now().strftime('%Y-%m-%d %H:%M:%S') }}";
              }
            ];
          }
          {
            id = "rocky_reset_cleaned_rooms_daily";
            alias = "Rocky: reset cleaned rooms daily";
            triggers = [
              {
                trigger = "time";
                at = "00:00:00";
              }
            ];
            actions = [
              {
                action = "input_boolean.turn_off";
                target.entity_id = [
                  "input_boolean.rocky_vacuumed_living_room"
                  "input_boolean.rocky_vacuumed_bedroom"
                  "input_boolean.rocky_vacuumed_bathroom"
                  "input_boolean.rocky_mopped_living_room"
                  "input_boolean.rocky_mopped_bedroom"
                  "input_boolean.rocky_mopped_bathroom"
                ];
              }
            ];
          }
          {
            id = "rocky_48h_clean_reminder";
            alias = "Rocky: 48h clean reminder";
            triggers = [
              {
                trigger = "time_pattern";
                minutes = 0;
              }
              {
                trigger = "state";
                entity_id = [
                  "person.jacob"
                  "person.sophie"
                ];
                to = "home";
              }
            ];
            conditions = [
              {
                condition = "state";
                entity_id = "binary_sensor.rocky_cleaning";
                state = "off";
              }
              {
                condition = "template";
                value_template = "{{ is_state('person.jacob', 'home') or is_state('person.sophie', 'home') }}";
              }
              {
                condition = "template";
                value_template = "{{ this.attributes.last_triggered is none or now() - this.attributes.last_triggered >= timedelta(hours=24) }}";
              }
              {
                condition = "template";
                value_template = ''
                  {% set fallback = states('sensor.rocky_last_clean_end') %}
                  {% set entities = [
                    'input_datetime.rocky_last_cleaned_living_room',
                    'input_datetime.rocky_last_cleaned_bedroom',
                    'input_datetime.rocky_last_cleaned_bathroom',
                  ] %}
                  {% set ns = namespace(overdue=false) %}
                  {% for entity in entities %}
                    {% set val = states(entity) %}
                    {% set ts = as_datetime(val, none) if val not in ['unknown', 'unavailable', ""] else as_datetime(fallback, none) %}
                    {% if ts is not none and now() - as_local(ts) >= timedelta(hours=48) %}
                      {% set ns.overdue = true %}
                    {% endif %}
                  {% endfor %}
                  {{ ns.overdue }}
                '';
              }
            ];
            actions = [
              {
                variables = {
                  overdue_rooms = ''
                    {% set fallback = states('sensor.rocky_last_clean_end') %}
                    {% set rooms = [
                      ('Living room', 'input_datetime.rocky_last_cleaned_living_room'),
                      ('Bedroom', 'input_datetime.rocky_last_cleaned_bedroom'),
                      ('Bathroom', 'input_datetime.rocky_last_cleaned_bathroom'),
                    ] %}
                    {% set ns = namespace(names=[]) %}
                    {% for name, entity in rooms %}
                      {% set val = states(entity) %}
                      {% set ts = as_datetime(val, none) if val not in ['unknown', 'unavailable', ""] else as_datetime(fallback, none) %}
                      {% if ts is not none and now() - as_local(ts) >= timedelta(hours=48) %}
                        {% set ns.names = ns.names + [name] %}
                      {% endif %}
                    {% endfor %}
                    {{ ns.names }}
                  '';
                  target_label = "{{ 'the whole house' if overdue_rooms | length == 3 else ('the ' ~ overdue_rooms[0] if overdue_rooms | length == 1 else overdue_rooms | join(' and ')) }}";
                  action_label = "{{ 'whole house' if overdue_rooms | length == 3 else overdue_rooms | join(' & ') }}";
                };
              }
              {
                "if" = [
                  {
                    condition = "state";
                    entity_id = "person.jacob";
                    state = "home";
                  }
                ];
                "then" = [
                  {
                    action = "notify.mobile_app_dumbo";
                    data = {
                      title = "rocky";
                      message = "I haven't cleaned {{ target_label }} in 2 days, can I clean now? Press and hold to send me.";
                      data = {
                        tag = "rocky_clean_reminder";
                        actions = [
                          {
                            action = "ROCKY_CLEAN_OVERDUE";
                            title = "Clean {{ action_label }}";
                          }
                        ];
                      };
                    };
                  }
                ];
              }
              {
                "if" = [
                  {
                    condition = "state";
                    entity_id = "person.sophie";
                    state = "home";
                  }
                ];
                "then" = [
                  {
                    action = "notify.mobile_app_not_connected";
                    data = {
                      title = "rocky";
                      message = "I haven't cleaned {{ target_label }} in 2 days, can I clean now? Press and hold to send me.";
                      data = {
                        tag = "rocky_clean_reminder";
                        actions = [
                          {
                            action = "ROCKY_CLEAN_OVERDUE";
                            title = "Clean {{ action_label }}";
                          }
                        ];
                      };
                    };
                  }
                ];
              }
            ];
          }
          {
            id = "rocky_clean_from_notification";
            alias = "Rocky: clean overdue rooms from notification";
            triggers = [
              {
                trigger = "event";
                event_type = "mobile_app_notification_action";
                event_data.action = "ROCKY_CLEAN_OVERDUE";
              }
            ];
            actions = [
              {
                action = "notify.mobile_app_dumbo";
                data = {
                  message = "clear_notification";
                  data.tag = "rocky_clean_reminder";
                };
                continue_on_error = true;
              }
              {
                action = "notify.mobile_app_not_connected";
                data = {
                  message = "clear_notification";
                  data.tag = "rocky_clean_reminder";
                };
                continue_on_error = true;
              }
              {
                variables.overdue_segments = ''
                  {% set fallback = states('sensor.rocky_last_clean_end') %}
                  {% set rooms = [
                    (1, 'input_datetime.rocky_last_cleaned_living_room'),
                    (2, 'input_datetime.rocky_last_cleaned_bedroom'),
                    (4, 'input_datetime.rocky_last_cleaned_bathroom'),
                  ] %}
                  {% set ns = namespace(ids=[]) %}
                  {% for seg, entity in rooms %}
                    {% set val = states(entity) %}
                    {% set ts = as_datetime(val, none) if val not in ['unknown', 'unavailable', ""] else as_datetime(fallback, none) %}
                    {% if ts is not none and now() - as_local(ts) >= timedelta(hours=48) %}
                      {% set ns.ids = ns.ids + [seg] %}
                    {% endif %}
                  {% endfor %}
                  {{ ns.ids if ns.ids | length > 0 else [1, 2, 4] }}
                '';
              }
              {
                action = "script.rocky_clean_remaining";
                data = {
                  only_while_away = false;
                  target_segments = "{{ overdue_segments }}";
                };
              }
            ];
          }
          {
            id = "rocky_sunday_all_day_charging";
            alias = "Rocky: allow all-day charging on Sunday";
            triggers = [
              {
                trigger = "time";
                at = "00:00:00";
              }
              {
                trigger = "homeassistant";
                event = "start";
              }
            ];
            actions = [
              {
                "if" = [
                  {
                    condition = "time";
                    weekday = [ "sun" ];
                  }
                ];
                "then" = [
                  {
                    action = "switch.turn_off";
                    target.entity_id = "switch.rocky_off_peak_charging";
                  }
                ];
                "else" = [
                  {
                    action = "switch.turn_on";
                    target.entity_id = "switch.rocky_off_peak_charging";
                  }
                ];
              }
            ];
          }
        ];
        script = {
          rocky_clean_remaining = {
            alias = "Rocky: clean remaining rooms";
            fields = {
              only_while_away = {
                description = "Abort before vac-and-mop pass if someone arrives home";
                default = true;
                selector.boolean = { };
              };
              target_segments = {
                description = "Room segment IDs to consider cleaning";
                default = [
                  1
                  2
                  4
                ];
                selector.object = { };
              };
            };
            sequence = [
              {
                condition = "state";
                entity_id = "binary_sensor.rocky_cleaning";
                state = "off";
              }
              {
                variables.vac_remaining = ''
                  {% set allowed = target_segments | default([1, 2, 4]) %}
                  {% set rooms = [
                    ('input_boolean.rocky_vacuumed_living_room', 1),
                    ('input_boolean.rocky_vacuumed_bedroom', 2),
                    ('input_boolean.rocky_vacuumed_bathroom', 4),
                  ] %}
                  {% set ns = namespace(ids=[]) %}
                  {% for entity, seg in rooms %}
                    {% if seg in allowed and not is_state(entity, 'on') %}
                      {% set ns.ids = ns.ids + [seg] %}
                    {% endif %}
                  {% endfor %}
                  {{ ns.ids }}
                '';
              }
              {
                "if" = [
                  {
                    condition = "template";
                    value_template = "{{ vac_remaining | length > 0 }}";
                  }
                ];
                "then" = [
                  {
                    action = "select.select_option";
                    target.entity_id = "select.living_room_rocky_cleaning_mode";
                    data.option = "vacuum";
                  }
                  {
                    action = "select.select_option";
                    target.entity_id = "select.rocky_mop_intensity";
                    data.option = "off";
                    continue_on_error = true;
                  }
                  {
                    action = "vacuum.set_fan_speed";
                    target.entity_id = "vacuum.rocky";
                    data.fan_speed = "{{ 'max_plus' if (only_while_away | default(true)) else 'balanced' }}";
                    continue_on_error = true;
                  }
                  {
                    action = "vacuum.send_command";
                    target.entity_id = "vacuum.rocky";
                    data = {
                      command = "app_segment_clean";
                      params = [
                        {
                          segments = "{{ vac_remaining }}";
                          repeat = 1;
                        }
                      ];
                    };
                  }
                  {
                    wait_template = "{{ is_state('binary_sensor.rocky_cleaning', 'on') }}";
                    timeout = "00:02:00";
                    continue_on_timeout = false;
                  }
                  {
                    wait_template = "{{ (is_state('binary_sensor.rocky_cleaning', 'off') and is_state('vacuum.rocky', 'docked') and is_state('sensor.rocky_status', 'charging')) or ((only_while_away | default(true)) and (is_state('device_tracker.dumbo', 'home') or is_state('device_tracker.not_connected', 'home'))) }}";
                    timeout = "02:00:00";
                    continue_on_timeout = false;
                  }
                  {
                    condition = "template";
                    value_template = "{{ not (only_while_away | default(true)) or (not is_state('device_tracker.dumbo', 'home') and not is_state('device_tracker.not_connected', 'home')) }}";
                  }
                  {
                    # Dock briefly reports charging before starting bin emptying.
                    delay = "00:00:10";
                  }
                  {
                    wait_template = "{{ is_state('sensor.rocky_status', 'charging') }}";
                    timeout = "00:05:00";
                    continue_on_timeout = false;
                  }
                ];
              }
              {
                condition = "template";
                value_template = "{{ not (only_while_away | default(true)) or (not is_state('device_tracker.dumbo', 'home') and not is_state('device_tracker.not_connected', 'home')) }}";
              }
              {
                condition = "state";
                entity_id = "sensor.rocky_vacuum_error";
                state = "none";
              }
              {
                variables.mop_remaining = ''
                  {% set allowed = target_segments | default([1, 2, 4]) %}
                  {% set rooms = [
                    ('input_boolean.rocky_mopped_living_room', 1),
                    ('input_boolean.rocky_mopped_bedroom', 2),
                    ('input_boolean.rocky_mopped_bathroom', 4),
                  ] %}
                  {% set ns = namespace(ids=[]) %}
                  {% for entity, seg in rooms %}
                    {% if seg in allowed and not is_state(entity, 'on') %}
                      {% set ns.ids = ns.ids + [seg] %}
                    {% endif %}
                  {% endfor %}
                  {{ ns.ids }}
                '';
              }
              {
                "if" = [
                  {
                    condition = "template";
                    value_template = "{{ mop_remaining | length > 0 }}";
                  }
                ];
                "then" = [
                  {
                    action = "select.select_option";
                    target.entity_id = "select.living_room_rocky_cleaning_mode";
                    data.option = "vac_and_mop";
                  }
                  {
                    action = "vacuum.set_fan_speed";
                    target.entity_id = "vacuum.rocky";
                    data.fan_speed = "{{ 'max' if (only_while_away | default(true)) else 'balanced' }}";
                    continue_on_error = true;
                  }
                  {
                    action = "select.select_option";
                    target.entity_id = "select.rocky_mop_intensity";
                    data.option = "high";
                    continue_on_error = true;
                  }
                  {
                    action = "select.select_option";
                    target.entity_id = "select.rocky_mop_mode";
                    data.option = "standard";
                    continue_on_error = true;
                  }
                  {
                    action = "vacuum.send_command";
                    target.entity_id = "vacuum.rocky";
                    data = {
                      command = "app_segment_clean";
                      params = [
                        {
                          segments = "{{ mop_remaining }}";
                          repeat = 1;
                        }
                      ];
                    };
                  }
                ];
              }
            ];
          };
          chromebook_wake = {
            alias = "Chromebook: wake";
            sequence = [
              {
                action = "notify.mobile_app_chromebook_tablet";
                data = {
                  message = "command_screen_brightness_level";
                  data.command = 80;
                };
              }
              {
                action = "notify.mobile_app_chromebook_tablet";
                data = {
                  message = "command_screen_on";
                  data.command = "keep_screen_on";
                };
              }
              {
                action = "notify.mobile_app_chromebook_tablet";
                data = {
                  message = "command_auto_screen_brightness";
                  data.command = "turn_on";
                };
              }
            ];
          };
          chromebook_sleep = {
            alias = "Chromebook: sleep";
            sequence = [
              {
                action = "notify.mobile_app_chromebook_tablet";
                data = {
                  message = "command_auto_screen_brightness";
                  data.command = "turn_off";
                };
              }
              {
                action = "notify.mobile_app_chromebook_tablet";
                data = {
                  message = "command_screen_brightness_level";
                  data.command = 0;
                };
              }
            ];
          };
        };
        calendar = [
          {
            platform = "caldav";
            url = "https://caldav.icloud.com/";
            calendars = [
              "Jacob"
              "Sophie"
              "Bears"
            ];
            username = "!include ${config.sops.secrets.apple-username.path}";
            password = "!include ${config.sops.secrets.apple-token.path}";
          }
        ];
        homeassistant.time_zone = config.host.timezone;
        http = {
          server_port = config.host.home-assistant.port;
          use_x_forwarded_for = true;
          trusted_proxies = [ "127.0.0.1" ];
        };
        homekit = [
          {
            name = "Home Assistant";
            port = config.host.home-assistant.homekitPort;
            filter.include_entity_globs = [
              "light.*"
              "scene.*"
            ];
            filter.exclude_entities = [
              "light.bedroom_1"
              "light.bedroom_2"
              "light.bedroom_3"
              "scene.bedroom_dim"
              "scene.bedroom_dim_2"
            ];
            filter.include_entities = [
              "sensor.alpstuga_air_quality_monitor_air_quality"
              "sensor.alpstuga_air_quality_monitor_carbon_dioxide"
              "sensor.alpstuga_air_quality_monitor_humidity"
              "sensor.alpstuga_air_quality_monitor_pm2_5"
              "sensor.alpstuga_air_quality_monitor_temperature"
            ];
          }
        ];
      };
    };

    networking.firewall.extraInputRules = ''
      ip saddr ${config.host.lanCidr} tcp dport { ${toString config.services.home-assistant.config.http.server_port}, ${toString config.host.home-assistant.homekitPort} } accept
      ip saddr ${config.host.lanCidr} udp dport { ${toString config.host.networking.mdnsPort}, ${toString config.host.home-assistant.matterPort} } accept
      # HomeKit and mDNS advertise link-local and ULA IPv6 addresses alongside IPv4.
      ip6 saddr { fc00::/7, fe80::/10 } tcp dport ${toString config.host.home-assistant.homekitPort} accept
      ip6 saddr { fc00::/7, fe80::/10 } udp dport { ${toString config.host.networking.mdnsPort}, ${toString config.host.home-assistant.matterPort} } accept
      # Matter reports target an ephemeral controller port after UDP conntrack expires.
      ip6 saddr { fc00::/7, fe80::/10 } udp sport ${toString config.host.home-assistant.matterPort} udp dport 32768-60999 accept
    '';
  };
}
