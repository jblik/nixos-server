{
  config,
  lib,
  pkgs,
  ...
}:
let
  webhookIdHass = config.sops.templates."ha-ai-notify-webhook-id-hass".path;
  webhookIdUser = config.sops.templates."ha-ai-notify-webhook-id-jblik".path;

  ai-notify = pkgs.writeShellApplication {
    name = "ai-notify";
    runtimeInputs = [
      pkgs.curl
      pkgs.jq
    ];
    text = ''
      title="''${1:-Antigravity}"
      message="''${2:-$(cat)}"
      webhook_id="$(tr -d '[:space:]' < ${webhookIdUser})"
      payload="$(jq -n --arg title "$title" --arg message "$message" '{title: $title, message: $message}')"
      curl -fsS -X POST \
        -H "Content-Type: application/json" \
        -d "$payload" \
        "http://127.0.0.1:${toString config.host.home-assistant.port}/api/webhook/$webhook_id" >/dev/null
    '';
  };

  unattended-notify = pkgs.writeShellApplication {
    name = "agy-unattended-notify";
    runtimeInputs = [
      ai-notify
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      payload="$(cat)"
      event="$(jq -r '.hookEventName // ""' <<< "$payload")"

      if [[ "''${AGY_UNATTENDED:-1}" == "0" ]]; then
        case "$event" in
          PreToolUse)
            tool="$(jq -r '.toolCall.name // ""' <<< "$payload")"
            if [[ "$tool" == "ask_question" ]]; then
              printf '{"decision":"allow"}\n'
            else
              printf '{"decision":"ask"}\n'
            fi
            ;;
          Stop) printf '{"decision":"stop"}\n' ;;
          *)    printf '{}\n' ;;
        esac
        exit 0
      fi

      cwd="$(jq -r '.cwd // ""' <<< "$payload")"

      notify_async() {
        nohup ai-notify "$1" "$2" >/dev/null 2>&1 &
      }

      case "$event" in
        SessionStart)
          printf '{"injectSteps":[{"systemMessage":{"systemMessage":"This session is running headless and unattended on nixos-server (detached tmux over SSH). Read and follow the unattended-tasks skill (~/.gemini/config/skills/unattended-tasks/SKILL.md) for this session."}}]}\n'
          ;;

        PreToolUse)
          tool="$(jq -r '.toolCall.name // ""' <<< "$payload")"
          if [[ "$tool" == "ask_question" ]]; then
            q="$(jq -r '.toolCall.args | tostring' <<< "$payload")"
            notify_async "Antigravity: input needed" "$(printf 'Workspace: %s\n\n%s' "$cwd" "$q")"
            printf '{"decision":"allow"}\n'
          elif [[ "$tool" == "run_command" ]]; then
            bypass="$(jq -r '.toolCall.args.BypassSandbox // false' <<< "$payload")"
            cmd="$(jq -r '.toolCall.args.CommandLine // ""' <<< "$payload")"
            if [[ "$bypass" == "true" ]]; then
              notify_async "Antigravity: approval needed" "$(printf 'Workspace: %s\nCommand: %s' "$cwd" "$cmd")"
            fi
            printf '{"decision":"ask"}\n'
          else
            printf '{"decision":"ask"}\n'
          fi
          ;;

        Stop)
          reason="$(jq -r '.terminationReason // ""' <<< "$payload")"
          err="$(jq -r '.error // ""' <<< "$payload")"
          idle="$(jq -r '.fullyIdle // false' <<< "$payload")"
          if [[ "$idle" == "true" ]]; then
            body="$(printf 'Workspace: %s\nReason: %s' "$cwd" "$reason")"
            if [[ -n "$err" ]]; then
              body="$(printf '%s\nError: %s' "$body" "$err")"
            fi
            notify_async "Antigravity: session stopped ($reason)" "$body"
          fi
          printf '{"decision":"stop"}\n'
          ;;

        *)
          printf '{}\n'
          ;;
      esac
    '';
  };

  quota-watch = pkgs.writeShellApplication {
    name = "agy-quota-watch";
    runtimeInputs = [
      ai-notify
      pkgs.antigravity-cli
      pkgs.coreutils
      pkgs.jq
      pkgs.procps
    ];
    text = ''
      state_dir="''${XDG_STATE_HOME:-$HOME/.local/state}/agy-quota-watch"
      has_exhausted=0
      if [[ -d "$state_dir" ]] && compgen -G "$state_dir/*" >/dev/null; then
        has_exhausted=1
      fi
      if ! pgrep -x agy >/dev/null && [[ "$has_exhausted" == "0" ]]; then
        exit 0
      fi

      usage_json="$(agy -p "/usage" --output-format json 2>/dev/null || true)"
      [[ -z "$usage_json" ]] && exit 0
      [[ "$(jq -r '.status // ""' <<< "$usage_json")" == "SUCCESS" ]] || exit 0

      mkdir -p "$state_dir"

      while IFS=$'\t' read -r id group name frac reset_time; do
        [[ -z "$id" ]] && continue
        marker="$state_dir/$id"

        is_zero="$(jq -rn --argjson f "$frac" 'if $f <= 0 then "1" else "0" end')"
        if [[ "$is_zero" == "1" ]]; then
          prev=""
          [[ -f "$marker" ]] && prev="$(cat "$marker")"
          if [[ "$prev" != "$reset_time" ]]; then
            printf '%s' "$reset_time" > "$marker"
            reset_local="$(date -d "$reset_time" "+%Y-%m-%d %H:%M %Z" 2>/dev/null || printf '%s' "$reset_time")"
            ai-notify "Antigravity: quota exhausted" \
              "$(printf '%s — %s: 0%% remaining.\nResets: %s' "$group" "$name" "$reset_local")"
          fi
        elif [[ -f "$marker" ]]; then
          rm -f "$marker"
          pct="$(jq -rn --argjson f "$frac" '($f * 100) | floor')"
          ai-notify "Antigravity: quota reset" \
            "$(printf '%s — %s is available again (%s%% remaining).' "$group" "$name" "$pct")"
        fi
      done < <(
        jq -r '
          .command.data.groups[]? as $g
          | $g.buckets[]?
          | [
              (.id // "unknown"),
              ($g.name // "Quota"),
              (.name // .window // "Limit"),
              ((.remaining_fraction // 1) | tostring),
              (.reset_time // "unknown")
            ]
          | @tsv
        ' <<< "$usage_json"
      )
    '';
  };

  hooksJson = builtins.toJSON {
    unattended-notifier = {
      SessionStart = [
        {
          type = "command";
          command = "${unattended-notify}/bin/agy-unattended-notify";
          timeout = 10;
        }
      ];
      PreToolUse = [
        {
          matcher = "ask_question|run_command";
          hooks = [
            {
              type = "command";
              command = "${unattended-notify}/bin/agy-unattended-notify";
              timeout = 10;
            }
          ];
        }
      ];
      Stop = [
        {
          type = "command";
          command = "${unattended-notify}/bin/agy-unattended-notify";
          timeout = 10;
        }
      ];
    };
  };

  unattendedSkill = ''
    ---
    name: unattended-tasks
    description: >-
      Use this skill when running a long-running or unattended task on nixos-server
      where the user is away from the keyboard and expects progress persisted on disk
      and push notifications via Home Assistant when input, approval, or quota reset is needed.
    ---

    # Unattended Task Workflow (nixos-server)

    This session is running headless on `nixos-server` (detached `tmux` over SSH). Lifecycle hooks and a background quota timer automatically send Home Assistant push notifications to the user's phone when approval is needed, when the session stops, or when model quota reaches 0% or resets.

    Follow these rules during unattended runs:

    1. **Persist state to disk**: Maintain a `PROGRESS.md` file (or task artifact) in the workspace tracking the plan, completed steps, key constraints, and the exact next action. Update it after every milestone so work survives auto-compaction, SSH disconnects, or quota resets.
    2. **Work headless**: Do not assume a local GUI, desktop browser, or interactive display is available on `nixos-server`. Use CLI tools and workspace-local operations.
    3. **Minimize unnecessary stalls**: Prefer sandboxed commands and workspace-local edits. Only request `BypassSandbox` or external access when genuinely required, and state *why* concisely in the command summary so the user can approve quickly when notified.
    4. **Checkpoint when blocked**: If you need a user decision or hit an unrecoverable blocker, update `PROGRESS.md` with current state, summarize the exact decision needed, and stop cleanly so the notification hook alerts the user.
    5. **Verify before finishing**: Run the project's existing test, build, or lint commands before declaring completion, and end with a concise summary of changes and verification results.
  '';
in
{
  config = lib.mkIf config.host.home-assistant.enable {
    sops.secrets.ha-ai-notify-webhook-id = { };

    sops.templates."ha-ai-notify-webhook-id-hass" = {
      owner = "hass";
      mode = "0400";
      restartUnits = [ "home-assistant.service" ];
      content = config.sops.placeholder.ha-ai-notify-webhook-id;
    };

    sops.templates."ha-ai-notify-webhook-id-jblik" = {
      owner = "jblik";
      mode = "0400";
      content = config.sops.placeholder.ha-ai-notify-webhook-id;
    };

    services.home-assistant.config."automation ai_notify" = [
      {
        id = "ai_notify_dumbo";
        alias = "AI: notify Dumbo";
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
            action = "notify.mobile_app_dumbo";
            data = {
              title = "{{ trigger.json.title | default('Antigravity') }}";
              message = "{{ trigger.json.message | default('Action required') }}";
              data.push.interruption-level = "time-sensitive";
            };
          }
        ];
      }
    ];

    environment.systemPackages = [
      ai-notify
      pkgs.jq
    ];

    # Keep jblik's systemd user manager (and agy-quota-watch.timer) running after SSH logout.
    users.users.jblik.linger = true;

    home-manager.users.jblik = {
      home.file = {
        ".gemini/config/hooks.json".text = hooksJson;
        ".gemini/config/skills/unattended-tasks/SKILL.md".text = unattendedSkill;
      };

      systemd.user.services.agy-quota-watch = {
        Unit.Description = "Notify via Home Assistant when Antigravity quota reaches 0%";
        Service = {
          Type = "oneshot";
          ExecStart = "${quota-watch}/bin/agy-quota-watch";
        };
      };

      systemd.user.timers.agy-quota-watch = {
        Unit.Description = "Poll Antigravity quota while agy is running";
        Timer = {
          OnBootSec = "2m";
          OnUnitActiveSec = "5m";
          Unit = "agy-quota-watch.service";
        };
        Install.WantedBy = [ "timers.target" ];
      };
    };
  };
}
