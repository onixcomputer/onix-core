# Terminal-agnostic Rex-to-Niri bridge:
#   rex-niri / rex-attach  local + remote Rex session attachments in Niri tiles
#   rex-fleet-tunnels      persistent SSH tunnels into $XDG_RUNTIME_DIR/rex-fleet
#   rex-niri-daemon        desktop prompts (rex.ui.*), URL open, and OSC 7501 alerts
{
  config,
  lib,
  osConfig ? null,
  pkgs,
  ...
}:
let
  rexNiriRaw = pkgs.callPackage ../../../../pkgs/rex-niri { };
  # Wrap rex-niri with the host's configured terminal default so Niri binds,
  # Noctalia plugins, and non-login shells never fall back to the compiled-in
  # Kitty default before a full session re-login.
  rexNiri = pkgs.symlinkJoin {
    name = "rex-niri-${rexNiriRaw.version}";
    paths = [ rexNiriRaw ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram "$out/bin/rex-niri" \
        --set-default REX_NIRI_TERMINAL "${config.apps.terminal.command}" \
        --set-default TERMINAL "${config.apps.terminal.command}"
    '';
    meta = rexNiriRaw.meta or { };
  };

  servicePath = "PATH=/etc/profiles/per-user/%u/bin:/run/current-system/sw/bin";
  # Keep instantfill-vm and unknown hosts confirmation-gated for remote open.
  trustedRemoteOpenHosts = "britton-desktop,aspen1,aspen2,britton-air,cproof-brittonr";
  portMeshPort = "18080";
  kilnUrl = "http://100.110.43.11:8095";
  isAspen3 = osConfig != null && (osConfig.networking.hostName or "") == "aspen3";
  portMeshBaseUrl = "https://aspen3-1.bison-tailor.ts.net:7444";

  rexAwayNotify = pkgs.writeShellApplication {
    name = "rex-away-notify";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
    ];
    text = ''
      host="''${REX_ALERT_HOST:-}"
      session_label="''${REX_ALERT_SESSION_LABEL:-}"
      state="''${REX_ALERT_STATE:-}"
      message="''${REX_ALERT_MESSAGE:-}"

      if [[ -z "$host" && -z "$session_label" && -z "$state" && -z "$message" ]]; then
        exit 0
      fi

      config_file="''${HOME:-}/.config/rex-niri/away-notify.env"
      if [[ -z "''${HOME:-}" || ! -f "$config_file" || -L "$config_file" || ! -r "$config_file" ]]; then
        exit 0
      fi

      mode="$(stat -c '%a' "$config_file" 2>/dev/null || true)"
      if [[ -n "$mode" ]]; then
        other_digit="''${mode: -1}"
        if (( (8#$other_digit & 2) != 0 )); then
          exit 0
        fi
      fi

      matrix_homeserver=""
      matrix_access_token=""
      matrix_room_id=""
      ntfy_url=""
      ntfy_token=""

      while IFS= read -r line || [[ -n "$line" ]]; do
        line="''${line%$'\r'}"
        line="''${line#"''${line%%[![:space:]]*}"}"
        [[ -z "$line" || "$line" == \#* ]] && continue
        [[ "$line" != *=* ]] && continue

        key="''${line%%=*}"
        val="''${line#*=}"
        key="''${key%"''${key##*[![:space:]]}"}"
        val="''${val#"''${val%%[![:space:]]*}"}"
        val="''${val%"''${val##*[![:space:]]}"}"

        if [[ "$val" == \"*\" && ''${#val} -ge 2 ]]; then
          val="''${val#\"}"
          val="''${val%\"}"
        elif [[ "$val" == \'*\' && ''${#val} -ge 2 ]]; then
          val="''${val#\'}"
          val="''${val%\'}"
        fi

        case "$key" in
          MATRIX_HOMESERVER) matrix_homeserver="$val" ;;
          MATRIX_ACCESS_TOKEN) matrix_access_token="$val" ;;
          MATRIX_ROOM_ID) matrix_room_id="$val" ;;
          NTFY_URL) ntfy_url="$val" ;;
          NTFY_TOKEN) ntfy_token="$val" ;;
          *) ;;
        esac
      done < "$config_file"

      title="Rex"
      if [[ -n "$host" && -n "$session_label" ]]; then
        title="Rex: ''${host}/''${session_label}"
      elif [[ -n "$host" ]]; then
        title="Rex: ''${host}"
      elif [[ -n "$session_label" ]]; then
        title="Rex: ''${session_label}"
      fi
      if [[ -n "$state" ]]; then
        title="''${title} [''${state}]"
      fi
      title="''${title//$'\r'/ }"
      title="''${title//$'\n'/ }"

      if [[ -n "$message" ]]; then
        body="''${title} — ''${message}"
      else
        body="$title"
      fi

      if [[ -n "$matrix_homeserver" && -n "$matrix_access_token" && -n "$matrix_room_id" ]]; then
        matrix_homeserver="''${matrix_homeserver%/}"
        encoded_room="$(jq -rn --arg r "$matrix_room_id" '$r | @uri')"
        txn_id="rex-$(date +%s%N)-$$"
        payload="$(jq -n --arg body "$body" '{ msgtype: "m.text", body: $body }')"
        curl -fsS --max-time 4 -X PUT \
          -H "Content-Type: application/json" \
          -H "Authorization: Bearer ''${matrix_access_token}" \
          --data-binary "$payload" \
          "''${matrix_homeserver}/_matrix/client/v3/rooms/''${encoded_room}/send/m.room.message/''${txn_id}" \
          >/dev/null 2>&1 || true
      fi

      if [[ -n "$ntfy_url" ]]; then
        ntfy_args=(
          -fsS
          --max-time 4
          -H "Title: ''${title}"
          -H "Priority: high"
          -H "Click: ${portMeshBaseUrl}/"
          --data-binary "$body"
        )
        if [[ -n "$ntfy_token" ]]; then
          ntfy_args+=(-H "Authorization: Bearer ''${ntfy_token}")
        fi
        curl "''${ntfy_args[@]}" "$ntfy_url" >/dev/null 2>&1 || true
      fi

      exit 0
    '';
  };

  adbIrohServe = pkgs.writeShellApplication {
    name = "adb-iroh-serve";
    runtimeInputs = [
      pkgs.android-tools
      pkgs.coreutils
      pkgs.dumbpipe
    ];
    text = ''
      state_dir="''${XDG_STATE_HOME:-$HOME/.local/state}/adb-iroh"
      secret_file="$state_dir/secret.key"
      ticket_file="$state_dir/serve.ticket"

      mkdir -p "$state_dir"
      chmod 0700 "$state_dir"

      if [[ ! -s "$secret_file" ]]; then
        umask 077
        od -An -N32 -tx1 /dev/urandom | tr -d ' \n' > "$secret_file"
        printf '\n' >> "$secret_file"
      fi
      chmod 0600 "$secret_file"

      IROH_SECRET="$(tr -d ' \r\n' < "$secret_file")"
      export IROH_SECRET

      adb start-server >/dev/null 2>&1 || true

      exec dumbpipe listen-tcp --host 127.0.0.1:5037 2> >(
        while IFS= read -r line; do
          printf '%s\n' "$line" >&2
          if [[ "$line" =~ (endpoint[a-zA-Z0-9]+) ]]; then
            umask 077
            printf '%s\n' "''${BASH_REMATCH[1]}" > "$ticket_file.tmp"
            chmod 0600 "$ticket_file.tmp"
            mv -f "$ticket_file.tmp" "$ticket_file"
          fi
        done
      )
    '';
  };

  adbIroh = pkgs.writeShellApplication {
    name = "adb-iroh";
    runtimeInputs = [
      pkgs.android-tools
      pkgs.coreutils
      pkgs.dumbpipe
      pkgs.gnugrep
      pkgs.openssh
      pkgs.systemd
    ];
    text = ''
      state_dir="''${XDG_STATE_HOME:-$HOME/.local/state}/adb-iroh"
      mkdir -p "$state_dir"
      chmod 0700 "$state_dir"

      usage() {
        cat >&2 <<'EOF'
      Usage:
        adb-iroh ticket [host]             Print local or remote host's Iroh ADB ticket
        adb-iroh connect [host] [port]     Start/refresh persistent Iroh ADB bridge (default: aspen3, 15037)
        adb-iroh stop [host]               Stop Iroh ADB bridge for host (default: aspen3)
        adb-iroh status                    Show local adb-iroh listener and client bridge units
        adb-iroh run [host] -- <adb...>    Auto-connect if needed and run adb over Iroh
        adb-iroh devices [host]            Shortcut for: adb-iroh run [host] -- devices -l
      EOF
      }

      fetch_ticket() {
        local host="$1"
        if [[ -z "$host" || "$host" == "local" ]]; then
          cat "$state_dir/serve.ticket"
          return 0
        fi
        local ssh_target="$host"
        if [[ "$host" != *@* ]]; then
          ssh_target="''${USER}@''${host}"
        fi
        local host_key="''${host#*@}"
        local ticket
        ticket="$(ssh -o BatchMode=yes -o ConnectTimeout=5 "$ssh_target" sh -s <<< 'cat "''${XDG_STATE_HOME:-$HOME/.local/state}/adb-iroh/serve.ticket"' 2>/dev/null | tr -d ' \r\n' || true)"
        if [[ -z "$ticket" ]]; then
          if [[ -s "$state_dir/$host_key.ticket" ]]; then
            tr -d ' \r\n' < "$state_dir/$host_key.ticket"
            return 0
          fi
          printf 'adb-iroh: could not read serve.ticket from %s\n' "$ssh_target" >&2
          return 1
        fi
        umask 077
        printf '%s\n' "$ticket" > "$state_dir/$host_key.ticket"
        chmod 0600 "$state_dir/$host_key.ticket"
        printf '%s\n' "$ticket"
      }

      connect_host() {
        local host="''${1:-aspen3}"
        local port="''${2:-15037}"
        local host_key="''${host#*@}"
        local unit="adb-iroh-''${host_key}"
        local ticket
        ticket="$(fetch_ticket "$host")"

        systemctl --user stop "''${unit}.service" 2>/dev/null || true
        systemctl --user reset-failed "''${unit}.service" 2>/dev/null || true
        systemd-run --user --unit="$unit" --collect \
          --description="Iroh remote ADB bridge to ''${host} (127.0.0.1:''${port})" \
          dumbpipe connect-tcp --addr "127.0.0.1:''${port}" "$ticket" >/dev/null

        for _ in $(seq 1 20); do
          if (exec 3<>/dev/tcp/127.0.0.1/"$port") 2>/dev/null; then
            exec 3>&-
            printf 'Connected 127.0.0.1:%s -> %s (Iroh ADB)\n' "$port" "$host" >&2
            return 0
          fi
          sleep 0.25
        done
        printf 'adb-iroh: timed out waiting for 127.0.0.1:%s\n' "$port" >&2
        return 1
      }

      cmd="''${1:-}"
      shift || true

      case "$cmd" in
        ticket)
          fetch_ticket "''${1:-}"
          ;;
        connect)
          connect_host "''${1:-aspen3}" "''${2:-15037}"
          ;;
        stop)
          host="''${1:-aspen3}"
          systemctl --user stop "adb-iroh-''${host}.service" 2>/dev/null || true
          ;;
        status)
          systemctl --user list-units "adb-iroh*" --all --no-pager
          ;;
        devices)
          host="''${1:-aspen3}"
          port="''${ADB_IROH_PORT:-15037}"
          if ! (exec 3<>/dev/tcp/127.0.0.1/"$port") 2>/dev/null; then
            connect_host "$host" "$port"
          else
            exec 3>&-
          fi
          ADB_SERVER_SOCKET="tcp:127.0.0.1:''${port}" exec adb devices -l
          ;;
        run)
          host="aspen3"
          if [[ $# -gt 0 && "''${1:-}" != "--" ]]; then
            host="$1"
            shift
          fi
          if [[ "''${1:-}" == "--" ]]; then
            shift
          fi
          port="''${ADB_IROH_PORT:-15037}"
          if ! (exec 3<>/dev/tcp/127.0.0.1/"$port") 2>/dev/null; then
            connect_host "$host" "$port"
          else
            exec 3>&-
          fi
          ADB_SERVER_SOCKET="tcp:127.0.0.1:''${port}" exec adb "$@"
          ;;
        -h | --help | "")
          usage
          ;;
        *)
          usage
          exit 1
          ;;
      esac
    '';
  };
  rexQuickToggle = pkgs.writeShellApplication {
    name = "rex-quick-toggle";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
      pkgs.jq
      pkgs.util-linux
    ];
    text = ''
      app_id="rex.scratch"
      session_name="scratch"
      rex_attach="${lib.getExe' rexNiri "rex-attach"}"
      terminal="''${REX_NIRI_TERMINAL:-${config.apps.terminal.command}}"
      runtime_dir="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

      if [[ -z "''${NIRI_SOCKET:-}" && -d "$runtime_dir" ]]; then
        latest_sock=""
        while IFS= read -r candidate; do
          [[ -S "$candidate" ]] && latest_sock="$candidate"
        done < <(find "$runtime_dir" -maxdepth 1 -type s -name 'niri.wayland-*.sock' -printf '%T@ %p\n' 2>/dev/null | sort -n | cut -d' ' -f2-)
        if [[ -n "$latest_sock" ]]; then
          export NIRI_SOCKET="$latest_sock"
        fi
      fi

      windows_json="$(niri msg --json windows 2>/dev/null || printf '[]')"
      win_id="$(jq -r --arg aid "$app_id" 'map(select(.app_id == $aid)) | .[0].id // empty' <<< "$windows_json")"

      if [[ -n "$win_id" ]]; then
        win_focused="$(jq -r --arg aid "$app_id" 'map(select(.app_id == $aid)) | .[0].is_focused // false' <<< "$windows_json")"
        if [[ "$win_focused" == "true" ]]; then
          # Dismiss only the Wayland client window; keep the persistent local Rex session alive.
          niri msg action close-window --id "$win_id" >/dev/null 2>&1 || true
          exit 0
        fi

        win_ws_id="$(jq -r --arg aid "$app_id" 'map(select(.app_id == $aid)) | .[0].workspace_id // empty' <<< "$windows_json")"
        ws_json="$(niri msg --json workspaces 2>/dev/null || printf '[]')"
        focused_ws_id="$(jq -r 'map(select(.is_focused == true)) | .[0].id // empty' <<< "$ws_json")"
        focused_ws_name="$(jq -r 'map(select(.is_focused == true)) | .[0].name // empty' <<< "$ws_json")"
        focused_ws_idx="$(jq -r 'map(select(.is_focused == true)) | .[0].idx // empty' <<< "$ws_json")"
        focused_output="$(jq -r 'map(select(.is_focused == true)) | .[0].output // empty' <<< "$ws_json")"
        win_output=""
        if [[ -n "$win_ws_id" ]]; then
          win_output="$(jq -r --argjson wid "$win_ws_id" 'map(select(.id == $wid)) | .[0].output // empty' <<< "$ws_json")"
        fi

        if [[ -n "$focused_output" && -n "$win_output" && "$win_output" != "$focused_output" ]]; then
          niri msg action move-window-to-monitor --id "$win_id" "$focused_output" >/dev/null 2>&1 || true
        fi

        target_ws="''${focused_ws_name:-$focused_ws_idx}"
        if [[ -n "$focused_ws_id" && "$win_ws_id" != "$focused_ws_id" && -n "$target_ws" ]]; then
          niri msg action move-window-to-workspace --window-id "$win_id" --focus false "$target_ws" >/dev/null 2>&1 || true
        fi

        niri msg action focus-window --id "$win_id" >/dev/null 2>&1 || true
        exit 0
      fi

      scratch_session_id=""
      if command -v rex >/dev/null 2>&1; then
        scratch_session_id="$(
          timeout --kill-after=0.3 2s rex --timeout 2s ls --json 2>/dev/null \
            | jq -r --arg lbl "$session_name" '.sessions[]? | select(.label == $lbl) | .session_id' \
            | head -n1 || true
        )"
      fi

      if [[ -n "$scratch_session_id" ]]; then
        attach_args=(--host local --session "$scratch_session_id" --app-id "$app_id")
      else
        attach_args=(--host local --new "$session_name" --app-id "$app_id")
      fi

      term_base="$(basename "$terminal")"
      case "$term_base" in
        kitty)
          setsid -f "$terminal" --class "$app_id" --title "Rex Scratch" "$rex_attach" "''${attach_args[@]}" >/dev/null 2>&1 < /dev/null
          ;;
        rio)
          setsid -f "$terminal" --app-id "$app_id" -e "$rex_attach" "''${attach_args[@]}" >/dev/null 2>&1 < /dev/null
          ;;
        ghostty)
          setsid -f "$terminal" "--class=$app_id" -e "$rex_attach" "''${attach_args[@]}" >/dev/null 2>&1 < /dev/null
          ;;
        foot | footclient)
          setsid -f "$terminal" "--app-id=$app_id" "$rex_attach" "''${attach_args[@]}" >/dev/null 2>&1 < /dev/null
          ;;
        alacritty)
          setsid -f "$terminal" --class "$app_id" -e "$rex_attach" "''${attach_args[@]}" >/dev/null 2>&1 < /dev/null
          ;;
        wezterm)
          setsid -f "$terminal" start --class "$app_id" -- "$rex_attach" "''${attach_args[@]}" >/dev/null 2>&1 < /dev/null
          ;;
        *)
          setsid -f "$terminal" -e "$rex_attach" "''${attach_args[@]}" >/dev/null 2>&1 < /dev/null
          ;;
      esac
    '';
  };

  rexFleetPreview = pkgs.writeShellApplication {
    name = "rex-fleet-preview";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
    ];
    text = ''
      # Fetch the last N ANSI-stripped non-empty lines of a Rex session/block
      # with a strict 1.5s budget so Noctalia hover popovers never stall.
      # Usage: rex-fleet-preview <host> [session-id] [block-id] [lines]
      host="''${1:-}"
      session_id="''${2:-}"
      block_id="''${3:-}"
      max_lines="''${4:-7}"

      is_safe_arg() {
        local v="$1"
        [[ -n "$v" && "$v" != -* && ! "$v" =~ [[:cntrl:]] ]]
      }

      if ! is_safe_arg "$host"; then
        exit 2
      fi
      if [[ -n "$session_id" && "$session_id" != "-" ]] && ! is_safe_arg "$session_id"; then
        exit 2
      fi
      if [[ -n "$block_id" && "$block_id" != "-" ]] && ! is_safe_arg "$block_id"; then
        exit 2
      fi
      if [[ ! "$max_lines" =~ ^[0-9]+$ ]]; then
        max_lines=7
      fi
      if (( max_lines < 1 )); then
        max_lines=1
      elif (( max_lines > 12 )); then
        max_lines=12
      fi

      if ! command -v rex >/dev/null 2>&1; then
        exit 1
      fi

      capture_args=(capture --format=text --trim)
      if [[ -n "$session_id" && "$session_id" != "-" ]]; then
        capture_args+=(--session "$session_id")
      fi
      if [[ -n "$block_id" && "$block_id" != "-" ]]; then
        capture_args+=(--block "$block_id")
      fi

      local_host="$(uname -n 2>/dev/null || true)"
      local_host="''${local_host%%.*}"
      runtime_dir="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
      fleet_sock="$runtime_dir/rex-fleet/''${host}.sock"

      raw_output=""
      if [[ "$host" == "local" || ( -n "$local_host" && "$host" == "$local_host" ) ]]; then
        raw_output="$(timeout --kill-after=0.25 1.5s rex --autostart=false --timeout 1.5s "''${capture_args[@]}" 2>/dev/null || true)"
      elif [[ -S "$fleet_sock" ]]; then
        raw_output="$(timeout --kill-after=0.25 1.5s rex --autostart=false --timeout 1.5s -S "unix://$fleet_sock" "''${capture_args[@]}" 2>/dev/null || true)"
        if [[ -z "$raw_output" ]]; then
          raw_output="$(timeout --kill-after=0.25 1.5s rex --autostart=false --timeout 1.5s -S "$host" "''${capture_args[@]}" 2>/dev/null || true)"
        fi
      else
        raw_output="$(timeout --kill-after=0.25 1.5s rex --autostart=false --timeout 1.5s -S "$host" "''${capture_args[@]}" 2>/dev/null || true)"
      fi

      if [[ -z "$raw_output" ]]; then
        exit 1
      fi

      printf '%s\n' "$raw_output" | awk -v max_lines="$max_lines" -v max_cols=92 '
        {
          # Strip ANSI CSI, OSC, 2-byte ESC sequences, and C0 control characters.
          gsub(/\033\[[0-9;?]*[ -\/]*[@-~]/, "")
          gsub(/\033\][^\007\033]*(\007|\033\\)/, "")
          gsub(/\033[@-Z\\-_]/, "")
          gsub(/\r/, "")
          gsub(/[\000-\010\013-\037\177]/, "")
          sub(/[ \t]+$/, "")
          if ($0 ~ /[^ \t]/) {
            if (length($0) > max_cols) {
              $0 = substr($0, 1, max_cols - 1) "…"
            }
            buf[count++] = $0
          }
        }
        END {
          start = count - max_lines
          if (start < 0) start = 0
          for (i = start; i < count; i++) {
            print buf[i]
          }
        }
      '
    '';
  };
in
{
  options.onix.rexNiri.packages = lib.mkOption {
    type = lib.types.attrsOf lib.types.package;
    internal = true;
    readOnly = true;
    default = {
      rex-niri = rexNiri;
      rex-quick-toggle = rexQuickToggle;
      rex-fleet-preview = rexFleetPreview;
    };
    description = "Rex-to-Niri bridge package, shared with Noctalia plugin and cockpit wiring.";
  };

  config = {
    home.packages = [
      rexNiri
      rexQuickToggle
      rexFleetPreview
      rexAwayNotify
      adbIroh
    ]
    ++ lib.optional isAspen3 adbIrohServe;

    home.sessionVariables = {
      REX_NIRI_TERMINAL = config.apps.terminal.command;
      REX_NIRI_ALLOW_REMOTE_OPEN = trustedRemoteOpenHosts;
      REX_NIRI_PORT_MESH_PORT = portMeshPort;
      REX_NIRI_IROH_GROUP = "bots.liquid";
    }
    // lib.optionalAttrs isAspen3 {
      REX_NIRI_PORT_MESH_BASE_URL = portMeshBaseUrl;
    };

    systemd.user.services = {
      rex-fleet-tunnels = {
        Unit = {
          Description = "Rex fleet persistent SSH tunnel supervisor";
          After = [
            "network-online.target"
            "rex.service"
          ];
        };
        Service = {
          Type = "simple";
          ExecStart = "${lib.getExe' rexNiri "rex-niri"} tunnels";
          Environment = [ servicePath ];
          Restart = "on-failure";
          RestartSec = 5;
        };
        Install = {
          WantedBy = [ "default.target" ];
        };
      };

      rex-niri-daemon = {
        Unit = {
          Description = "Rex-to-Niri desktop bridge daemon";
          After = [
            "graphical-session.target"
            "rex.service"
            "rex-fleet-tunnels.service"
          ];
          PartOf = [ "graphical-session.target" ];
        };
        Service = {
          Type = "simple";
          ExecStart = "${lib.getExe' rexNiri "rex-niri"} daemon";
          Environment = [
            servicePath
            "REX_NIRI_TERMINAL=${config.apps.terminal.command}"
            "REX_NIRI_ALLOW_REMOTE_OPEN=${trustedRemoteOpenHosts}"
            "REX_NIRI_PORT_MESH_PORT=${portMeshPort}"
            "REX_NIRI_IROH_GROUP=bots.liquid"
            "REX_NIRI_KILN_URL=${kilnUrl}"
          ]
          ++ lib.optionals isAspen3 [
            "REX_NIRI_PORT_MESH_BASE_URL=${portMeshBaseUrl}"
            "REX_NIRI_AWAY_NOTIFY_CMD=${lib.getExe rexAwayNotify}"
          ];
          Restart = "on-failure";
          RestartSec = 3;
        };
        Install = {
          WantedBy = [ "graphical-session.target" ];
        };
      };

      adb-iroh-serve = lib.mkIf isAspen3 {
        Unit = {
          Description = "Expose local ADB server (127.0.0.1:5037) over persistent Iroh dumbpipe";
          After = [ "network-online.target" ];
        };
        Service = {
          Type = "simple";
          ExecStart = lib.getExe adbIrohServe;
          Restart = "on-failure";
          RestartSec = 5;
        };
        Install = {
          WantedBy = [ "default.target" ];
        };
      };
    };
  };
}
