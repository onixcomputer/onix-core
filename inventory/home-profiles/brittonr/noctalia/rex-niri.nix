# Terminal-agnostic Rex-to-Niri bridge:
#   rex-niri / rex-attach  local + remote Rex session attachments in Niri tiles
#   rex-fleet-tunnels      opt-in legacy SSH tunnels (retired by default under onix-mesh Dataspace continuity)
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
  hostName = if osConfig != null then (osConfig.networking.hostName or "") else "";
  isAspen3 = hostName == "aspen3";
  isBrittonDesktop = hostName == "britton-desktop";
  portMeshPort = toString (
    if osConfig != null then
      (osConfig.onix.rex.portMeshServe.localPort or (
        if (osConfig.services.traefik.enable or false) then 18088 else 18080
      ))
    else
      18080
  );
  meshContinuityPort = toString (
    if osConfig != null then (osConfig.services.onix-mesh.continuityHttpPort or 18090) else 18090
  );
  meshContinuityMode =
    if osConfig != null then
      (osConfig.services.onix-mesh.continuityMode or "dataspace")
    else
      "dataspace";
  meshDataspacePort =
    if osConfig != null then
      (osConfig.services.onix-mesh.dataspacePort or "onix.mesh.continuity.dataspace.v1")
    else
      "onix.mesh.continuity.dataspace.v1";
  meshContinuityUrl = "http://127.0.0.1:${meshContinuityPort}";
  meshPeersCsv =
    if osConfig != null && (osConfig.services.onix-mesh.peers or [ ]) != [ ] then
      lib.concatStringsSep "," (map (peer: peer.iroh_url) osConfig.services.onix-mesh.peers)
    else
      "";
  legacySshTunnelsEnabled =
    config.onix.rexNiri.legacySshTunnels.enable
    || (
      osConfig != null
      && (
        (osConfig.services.onix-mesh.legacySshTunnels.enable or false)
        || (osConfig.onix.rex.legacySshTunnels.enable or false)
      )
    );
  kilnUrl = if isBrittonDesktop then "http://127.0.0.1:8095" else "http://192.168.1.252:8095";
  speachesUrl = if isAspen3 then "http://127.0.0.1:13305" else "http://192.168.1.132:13305";
  portMeshBaseUrl = meshContinuityUrl;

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

  rexPixelApp = pkgs.writeShellApplication {
    name = "rex-pixel-app";
    runtimeInputs = [
      pkgs.android-tools
      pkgs.coreutils
      pkgs.fuzzel
      pkgs.gawk
      pkgs.gnugrep
      pkgs.gnused
      pkgs.libnotify
      pkgs.scrcpy
      adbIroh
    ];
    text = ''
      usage() {
        cat >&2 <<'EOF'
      Usage:
        rex-pixel-app                  Mirror full Pixel screen via scrcpy
        rex-pixel-app --pick           Pick a launchable Pixel app via fuzzel in a virtual display
        rex-pixel-app <package_name>   Launch <package_name> in a virtual-display Niri window
      EOF
      }

      notify_err() {
        local msg="$1"
        printf 'rex-pixel-app: %s\n' "$msg" >&2
        notify-send -u critical "Pixel App" "$msg" >/dev/null 2>&1 || true
      }

      resolve_pixel_serial() {
        local devices serial port iroh_host
        devices="$(adb devices 2>/dev/null | awk 'NR > 1 && $2 == "device" { print $1 }' || true)"
        if printf '%s\n' "$devices" | grep -Fxq "127.0.0.1:15555"; then
          printf '%s\n' "127.0.0.1:15555"
          return 0
        fi
        serial="$(printf '%s\n' "$devices" | head -n 1)"
        if [[ -n "$serial" ]]; then
          printf '%s\n' "$serial"
          return 0
        fi

        if command -v adb-iroh >/dev/null 2>&1; then
          iroh_host="''${REX_PIXEL_IROH_HOST:-aspen3}"
          port="''${ADB_IROH_PORT:-15037}"
          if ! (exec 3<>/dev/tcp/127.0.0.1/"$port") 2>/dev/null; then
            adb-iroh connect "$iroh_host" "$port" >/dev/null 2>&1 || true
          else
            exec 3>&-
          fi
          if (exec 3<>/dev/tcp/127.0.0.1/"$port") 2>/dev/null; then
            exec 3>&-
            devices="$(ADB_SERVER_SOCKET="tcp:127.0.0.1:''${port}" adb devices 2>/dev/null | awk 'NR > 1 && $2 == "device" { print $1 }' || true)"
            if printf '%s\n' "$devices" | grep -Fxq "127.0.0.1:15555"; then
              printf 'iroh:%s\n' "127.0.0.1:15555"
              return 0
            fi
            serial="$(printf '%s\n' "$devices" | head -n 1)"
            if [[ -n "$serial" ]]; then
              printf 'iroh:%s\n' "$serial"
              return 0
            fi
          fi
        fi
        return 1
      }

      pick_mode=0
      pkg=""
      case "''${1:-}" in
        -h | --help)
          usage
          exit 0
          ;;
        --pick)
          pick_mode=1
          ;;
        "")
          ;;
        -*)
          printf 'rex-pixel-app: unknown option: %s\n' "$1" >&2
          usage
          exit 1
          ;;
        *)
          pkg="$1"
          ;;
      esac

      resolved="$(resolve_pixel_serial || true)"
      if [[ -z "$resolved" ]]; then
        notify_err "Pixel unreachable (no local or adb-iroh ADB device found)"
        exit 1
      fi

      if [[ "$resolved" == iroh:* ]]; then
        export ADB_SERVER_SOCKET="tcp:127.0.0.1:''${ADB_IROH_PORT:-15037}"
        serial="''${resolved#iroh:}"
      else
        serial="$resolved"
      fi

      if [[ "$pick_mode" -eq 1 ]]; then
        apps="$(
          adb -s "$serial" shell cmd package query-activities --brief \
            -a android.intent.action.MAIN -c android.intent.category.LAUNCHER 2>/dev/null \
            | tr -d '\r' \
            | sed -nE 's|^[[:space:]]*([A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+)/.*$|\1|p' \
            | sort -u || true
        )"
        if [[ -z "$apps" ]]; then
          apps="$(
            adb -s "$serial" shell pm list packages -3 2>/dev/null \
              | tr -d '\r' \
              | sed -n 's/^package://p' \
              | sort -u || true
          )"
        fi
        if [[ -z "$apps" ]]; then
          notify_err "Could not list launchable apps on Pixel ($serial)"
          exit 1
        fi
        pkg="$(printf '%s\n' "$apps" | fuzzel --dmenu --prompt="Pixel App ❯ " || true)"
        if [[ -z "$pkg" ]]; then
          exit 0
        fi
      fi

      if [[ -n "$pkg" ]]; then
        if [[ ! "$pkg" =~ ^[A-Za-z0-9._]+$ ]]; then
          notify_err "Invalid Android package name: $pkg"
          exit 1
        fi
        if ! scrcpy \
          --serial "$serial" \
          --new-display=1080x2200/420 \
          --start-app="$pkg" \
          --window-title="Pixel · $pkg" \
          --video-codec=h265 \
          --no-audio-playback; then
          rc=$?
          notify_err "Failed to launch $pkg on Pixel ($serial)"
          exit "$rc"
        fi
      else
        if ! scrcpy \
          --serial "$serial" \
          --window-title="Pixel Mirror" \
          --video-codec=h265 \
          --no-audio-playback; then
          rc=$?
          notify_err "Failed to mirror Pixel ($serial)"
          exit "$rc"
        fi
      fi
    '';
  };

  rexPixelCamera = pkgs.writeShellApplication {
    name = "rex-pixel-camera";
    runtimeInputs = [
      pkgs.android-tools
      pkgs.coreutils
      pkgs.gawk
      pkgs.gnugrep
      pkgs.libnotify
      pkgs.procps
      pkgs.scrcpy
      adbIroh
    ];
    text = ''
      notify_info() {
        notify-send "Pixel Camera" "$1" >/dev/null 2>&1 || true
      }

      notify_err() {
        local msg="$1"
        printf 'rex-pixel-camera: %s\n' "$msg" >&2
        notify-send -u critical "Pixel Camera" "$msg" >/dev/null 2>&1 || true
      }

      if pgrep -f "scrcpy.*--video-source=camera" >/dev/null 2>&1; then
        pkill -f "scrcpy.*--video-source=camera" >/dev/null 2>&1 || true
        notify_info "Pixel Camera stopped"
        exit 0
      fi

      resolve_pixel_serial() {
        local devices serial port iroh_host
        devices="$(adb devices 2>/dev/null | awk 'NR > 1 && $2 == "device" { print $1 }' || true)"
        if printf '%s\n' "$devices" | grep -Fxq "127.0.0.1:15555"; then
          printf '%s\n' "127.0.0.1:15555"
          return 0
        fi
        serial="$(printf '%s\n' "$devices" | head -n 1)"
        if [[ -n "$serial" ]]; then
          printf '%s\n' "$serial"
          return 0
        fi

        if command -v adb-iroh >/dev/null 2>&1; then
          iroh_host="''${REX_PIXEL_IROH_HOST:-aspen3}"
          port="''${ADB_IROH_PORT:-15037}"
          if ! (exec 3<>/dev/tcp/127.0.0.1/"$port") 2>/dev/null; then
            adb-iroh connect "$iroh_host" "$port" >/dev/null 2>&1 || true
          else
            exec 3>&-
          fi
          if (exec 3<>/dev/tcp/127.0.0.1/"$port") 2>/dev/null; then
            exec 3>&-
            devices="$(ADB_SERVER_SOCKET="tcp:127.0.0.1:''${port}" adb devices 2>/dev/null | awk 'NR > 1 && $2 == "device" { print $1 }' || true)"
            if printf '%s\n' "$devices" | grep -Fxq "127.0.0.1:15555"; then
              printf 'iroh:%s\n' "127.0.0.1:15555"
              return 0
            fi
            serial="$(printf '%s\n' "$devices" | head -n 1)"
            if [[ -n "$serial" ]]; then
              printf 'iroh:%s\n' "$serial"
              return 0
            fi
          fi
        fi
        return 1
      }

      resolved="$(resolve_pixel_serial || true)"
      if [[ -z "$resolved" ]]; then
        notify_err "Pixel unreachable (no local or adb-iroh ADB device found)"
        exit 1
      fi

      if [[ "$resolved" == iroh:* ]]; then
        export ADB_SERVER_SOCKET="tcp:127.0.0.1:''${ADB_IROH_PORT:-15037}"
        serial="''${resolved#iroh:}"
      else
        serial="$resolved"
      fi

      camera_size="''${REX_PIXEL_CAMERA_SIZE:-1920x1080}"
      sink="''${REX_PIXEL_CAMERA_V4L2_SINK:-/dev/video10}"
      if [[ -c "$sink" && -w "$sink" ]]; then
        scrcpy \
          --serial "$serial" \
          --video-source=camera \
          --camera-facing=back \
          --camera-size="$camera_size" \
          --v4l2-sink="$sink" \
          --no-playback \
          </dev/null >/dev/null 2>&1 &
        cam_pid=$!
        sleep 0.6
        if kill -0 "$cam_pid" 2>/dev/null; then
          disown "$cam_pid" 2>/dev/null || true
          notify_info "Pixel ''${camera_size} Continuity Camera live on $sink"
          exit 0
        fi
        notify_err "Failed to start Pixel Continuity Camera on $sink"
        exit 1
      fi

      scrcpy \
        --serial "$serial" \
        --video-source=camera \
        --camera-facing=back \
        --camera-size="$camera_size" \
        --window-title="Pixel Camera" \
        </dev/null >/dev/null 2>&1 &
      cam_pid=$!
      sleep 0.6
      if kill -0 "$cam_pid" 2>/dev/null; then
        disown "$cam_pid" 2>/dev/null || true
        notify_info "Pixel ''${camera_size} Camera preview live"
        exit 0
      fi
      notify_err "Failed to start Pixel Camera preview"
      exit 1
    '';
  };

  rexDrop = pkgs.writeShellApplication {
    name = "rex-drop";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.gnugrep
      pkgs.jq
      pkgs.libnotify
      pkgs.wl-clipboard
      rexNiri
    ];
    text = ''
      usage() {
        cat >&2 <<'EOF'
      Usage:
        rex-drop <file> [--to <target>]   Drop file to Pixel/device via rex-niri drop
        rex-drop                          Drop Wayland clipboard image (PNG) to comet, or push clipboard text to Continuity
      EOF
      }

      notify_info() {
        notify-send "Rex Drop" "$1" >/dev/null 2>&1 || true
      }

      notify_err() {
        local msg="$1"
        printf 'rex-drop: %s\n' "$msg" >&2
        notify-send -u critical "Rex Drop" "$msg" >/dev/null 2>&1 || true
      }

      if [[ $# -gt 0 ]]; then
        case "$1" in
          -h | --help)
            usage
            exit 0
            ;;
          *)
            exec rex-niri drop "$@"
            ;;
        esac
      fi

      tmp_dir="$(mktemp -d)"
      chmod 0700 "$tmp_dir"
      trap 'rm -rf "$tmp_dir"' EXIT

      types="$(wl-paste --list-types 2>/dev/null || true)"
      if printf '%s\n' "$types" | grep -Eq '^image/png([[:space:];]|$)'; then
        ts="$(date +%Y%m%d-%H%M%S)"
        img_name="pixel-clip-''${ts}.png"
        img_path="''${tmp_dir}/''${img_name}"
        if ! wl-paste --type image/png > "$img_path" 2>/dev/null || [[ ! -s "$img_path" ]]; then
          notify_err "Failed to read PNG image from Wayland clipboard"
          exit 1
        fi
        if rex-niri drop "$img_path" --to comet; then
          notify_info "Dropped ''${img_name} → comet"
          exit 0
        fi
        notify_err "Failed to drop clipboard image to comet"
        exit 1
      fi

      clip_file="''${tmp_dir}/clip.txt"
      payload_file="''${tmp_dir}/payload.json"
      wl-paste --no-newline > "$clip_file" 2>/dev/null || true
      if [[ ! -s "$clip_file" ]]; then
        notify_err "Wayland clipboard is empty"
        exit 1
      fi

      source_host="''${HOSTNAME:-$(uname -n 2>/dev/null || printf 'linux')}"
      jq -Rs --arg source "$source_host" '{ text: ., source: $source, is_otp: false }' < "$clip_file" > "$payload_file"

      local_port="''${REX_NIRI_PORT_MESH_PORT:-${portMeshPort}}"
      local_origin="http://127.0.0.1:''${local_port}"
      fallback_origin="''${REX_NIRI_PORT_MESH_BASE_URL:-${portMeshBaseUrl}}"
      fallback_origin="''${fallback_origin%/}"

      push_clip() {
        local origin="$1"
        curl -fsS --max-time 4 -X POST \
          -H "Content-Type: application/json" \
          -H "X-Rex-Cockpit: 1" \
          -H "Origin: ''${origin}" \
          --data-binary @- \
          "''${origin}/api/continuity/clipboard" < "$payload_file" >/dev/null 2>&1
      }

      if push_clip "$local_origin" || { [[ -n "$fallback_origin" && "$fallback_origin" != "$local_origin" ]] && push_clip "$fallback_origin"; }; then
        notify_info "Pushed clipboard text to Continuity ring"
        exit 0
      fi

      notify_err "Failed to push clipboard text to Continuity API"
      exit 1
    '';
  };

  daemonBinPath = lib.makeBinPath [
    pkgs.fuzzel
    pkgs.libnotify
    pkgs.scrcpy
    pkgs.wl-clipboard
    rexNiri
    rexPixelApp
    rexPixelCamera
    rexDrop
  ];
  daemonServicePath = "PATH=${daemonBinPath}:/etc/profiles/per-user/%u/bin:/run/current-system/sw/bin";
in
{
  options.onix.rexNiri = {
    legacySshTunnels.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Opt-in compatibility flag re-enabling the legacy `rex-fleet-tunnels`
        SSH tunnel supervisor user unit. Defaults to `false` under `onix-mesh`
        Aspen Dataspace continuity (`http://127.0.0.1:18090`,
        `ONIX_MESH_CONTINUITY_MODE=dataspace`).
      '';
    };

    packages = lib.mkOption {
      type = lib.types.attrsOf lib.types.package;
      internal = true;
      readOnly = true;
      default = {
        rex-niri = rexNiri;
        rex-quick-toggle = rexQuickToggle;
        rex-fleet-preview = rexFleetPreview;
        rex-pixel-app = rexPixelApp;
        rex-pixel-camera = rexPixelCamera;
        rex-drop = rexDrop;
      };
      description = "Rex-to-Niri bridge package, shared with Noctalia plugin and cockpit wiring.";
    };
  };

  config = {
    home.packages = [
      rexNiri
      rexQuickToggle
      rexFleetPreview
      rexAwayNotify
      adbIroh
      rexPixelApp
      rexPixelCamera
      rexDrop
      pkgs.scrcpy
      pkgs.wl-clipboard
    ]
    ++ lib.optional isAspen3 adbIrohServe;

    home.sessionVariables = {
      REX_NIRI_TERMINAL = config.apps.terminal.command;
      REX_NIRI_ALLOW_REMOTE_OPEN = trustedRemoteOpenHosts;
      REX_NIRI_PORT_MESH_PORT = portMeshPort;
      REX_NIRI_PORT_MESH_BASE_URL = portMeshBaseUrl;
      REX_NIRI_IROH_GROUP = "bots.liquid";
      ONIX_MESH_CONFIG = "/etc/aspen-fabric/onix-mesh.json";
      ONIX_MESH_CONTINUITY_MODE = meshContinuityMode;
      ONIX_MESH_DATASPACE_PORT = meshDataspacePort;
      ONIX_MESH_CONTINUITY_URL = meshContinuityUrl;
      REX_NIRI_LEGACY_SSH_TUNNELS = if legacySshTunnelsEnabled then "1" else "0";
    }
    // lib.optionalAttrs (meshPeersCsv != "") {
      ONIX_MESH_PEERS = meshPeersCsv;
    };

    systemd.user.services = {
      # Retired by default in favor of `services.onix-mesh` Aspen Dataspace continuity.
      rex-fleet-tunnels = lib.mkIf legacySshTunnelsEnabled {
        Unit = {
          Description = "Opt-in legacy Rex fleet persistent SSH tunnel supervisor";
          After = [
            "network-online.target"
            "rex.service"
          ];
        };
        Service = {
          Type = "simple";
          ExecStart = "${lib.getExe' rexNiri "rex-niri"} tunnels";
          Environment = [
            servicePath
            "ONIX_MESH_CONTINUITY_MODE=legacy-ssh"
            "REX_NIRI_LEGACY_SSH_TUNNELS=1"
          ];
          Restart = "on-failure";
          RestartSec = 5;
        };
        Install = {
          WantedBy = [ "default.target" ];
        };
      };

      rex-niri-daemon = lib.mkIf (!isBrittonDesktop) {
        Unit = {
          Description = "Rex-to-Niri desktop bridge daemon";
          After = [
            "graphical-session.target"
            "rex.service"
          ]
          ++ lib.optional legacySshTunnelsEnabled "rex-fleet-tunnels.service";
          PartOf = [ "graphical-session.target" ];
        };
        Service = {
          Type = "simple";
          ExecStart = "${lib.getExe' rexNiri "rex-niri"} daemon";
          Environment = [
            daemonServicePath
            "REX_NIRI_TERMINAL=${config.apps.terminal.command}"
            "REX_NIRI_ALLOW_REMOTE_OPEN=${trustedRemoteOpenHosts}"
            "REX_NIRI_PORT_MESH_PORT=${portMeshPort}"
            "REX_NIRI_PORT_MESH_BASE_URL=${portMeshBaseUrl}"
            "REX_NIRI_IROH_GROUP=bots.liquid"
            "REX_NIRI_KILN_URL=${kilnUrl}"
            "REX_NIRI_SPEACHES_URL=${speachesUrl}"
            "ONIX_MESH_CONFIG=/etc/aspen-fabric/onix-mesh.json"
            "ONIX_MESH_CONTINUITY_MODE=${meshContinuityMode}"
            "ONIX_MESH_DATASPACE_PORT=${meshDataspacePort}"
            "ONIX_MESH_CONTINUITY_URL=${meshContinuityUrl}"
            "REX_NIRI_LEGACY_SSH_TUNNELS=${if legacySshTunnelsEnabled then "1" else "0"}"
          ]
          ++ lib.optional (meshPeersCsv != "") "ONIX_MESH_PEERS=${meshPeersCsv}"
          ++ lib.optionals isAspen3 [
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
