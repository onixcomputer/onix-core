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
  rexNiri = pkgs.callPackage ../../../../pkgs/rex-niri { };

  servicePath = "PATH=/etc/profiles/per-user/%u/bin:/run/current-system/sw/bin";
  # Keep instantfill-vm and unknown hosts confirmation-gated for remote open.
  trustedRemoteOpenHosts = "britton-desktop,aspen1,aspen2,britton-air,cproof-brittonr";
  hasTraefik = osConfig != null && (osConfig.services.traefik.enable or false);
  configuredPortMeshPort =
    if osConfig != null then (osConfig.onix.rex.portMeshServe.localPort or 18080) else 18080;
  portMeshPort = toString (
    if configuredPortMeshPort != 18080 then
      configuredPortMeshPort
    else if hasTraefik then
      18088
    else
      18080
  );
  kilnUrl = "http://100.110.43.11:8095";
  hostName = if osConfig != null then (osConfig.networking.hostName or "") else "";
  isAspen3 = hostName == "aspen3";
  isBrittonDesktop = hostName == "britton-desktop";
  portMeshBaseUrl = "https://britton-desktop.bison-tailor.ts.net:7444";
  # OpenAI-compatible Whisper transcription endpoint: lemonade-aspen3 serves
  # Whisper-Large-v3-Turbo on :13305/v1/audio/transcriptions (no Speaches
  # container is deployed on britton-desktop).
  speachesUrl =
    if isAspen3 then "http://127.0.0.1:13305" else "http://aspen3-1.bison-tailor.ts.net:13305";
  speachesModel = "Whisper-Large-v3-Turbo";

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
  onixPixelSync = pkgs.writeShellApplication {
    name = "onix-pixel-sync";
    runtimeInputs = [
      pkgs.android-tools
      pkgs.coreutils
      pkgs.gawk
      pkgs.gnugrep
      adbIroh
    ];
    text = ''
      usage() {
        cat >&2 <<'EOF'
      Usage:
        onix-pixel-sync [options]

      Options:
        --device, -s <serial>  ADB device serial (auto-detects local adb, then adb-iroh)
        --iroh-host <host>     Host for adb-iroh fallback (default: aspen3)
        --apk <path>           Install APK via `adb install -r -t <path>` before reconciling
        --set-assistant        Set ch.onixresearch.rexbridge as Android Assistant
        -h, --help             Show this help
      EOF
      }

      device=""
      iroh_host="aspen3"
      apk_path=""
      set_assistant=0

      while [ "$#" -gt 0 ]; do
        case "$1" in
          --device | -s)
            if [ "$#" -lt 2 ]; then
              echo "onix-pixel-sync: $1 requires an argument" >&2
              exit 1
            fi
            device="$2"
            shift 2
            ;;
          --iroh-host)
            if [ "$#" -lt 2 ]; then
              echo "onix-pixel-sync: --iroh-host requires an argument" >&2
              exit 1
            fi
            iroh_host="$2"
            shift 2
            ;;
          --apk)
            if [ "$#" -lt 2 ]; then
              echo "onix-pixel-sync: --apk requires an argument" >&2
              exit 1
            fi
            apk_path="$2"
            shift 2
            ;;
          --set-assistant)
            set_assistant=1
            shift
            ;;
          -h | --help)
            usage
            exit 0
            ;;
          *)
            echo "onix-pixel-sync: unknown argument: $1" >&2
            usage
            exit 1
            ;;
        esac
      done

      if [ -n "$apk_path" ] && [ ! -f "$apk_path" ]; then
        echo "onix-pixel-sync: APK not found: $apk_path" >&2
        exit 1
      fi

      list_online_devices() {
        awk 'NR > 1 && $2 == "device" { print $1 }'
      }

      use_iroh=0
      transport_label="local"

      local_devices="$(adb devices 2>/dev/null | list_online_devices || true)"
      if [ -n "$device" ]; then
        if printf '%s\n' "$local_devices" | grep -Fxq "$device"; then
          use_iroh=0
          transport_label="local"
        else
          iroh_devices="$(adb-iroh run "$iroh_host" -- devices 2>/dev/null | list_online_devices || true)"
          if printf '%s\n' "$iroh_devices" | grep -Fxq "$device"; then
            use_iroh=1
            transport_label="adb-iroh:''${iroh_host}"
          else
            echo "onix-pixel-sync: device '$device' not online locally or via adb-iroh ($iroh_host)" >&2
            exit 1
          fi
        fi
      else
        if [ -n "$local_devices" ]; then
          device="$(printf '%s\n' "$local_devices" | head -n 1)"
          use_iroh=0
          transport_label="local"
        else
          iroh_devices="$(adb-iroh run "$iroh_host" -- devices 2>/dev/null | list_online_devices || true)"
          if [ -n "$iroh_devices" ]; then
            device="$(printf '%s\n' "$iroh_devices" | head -n 1)"
            use_iroh=1
            transport_label="adb-iroh:''${iroh_host}"
          else
            echo "onix-pixel-sync: no online ADB device found locally or via adb-iroh ($iroh_host)" >&2
            exit 1
          fi
        fi
      fi

      run_adb() {
        if [ "$use_iroh" -eq 1 ]; then
          adb-iroh run "$iroh_host" -- -s "$device" "$@"
        else
          adb -s "$device" "$@"
        fi
      }

      is_installed() {
        local pkg="$1"
        run_adb shell pm path "$pkg" 2>/dev/null | tr -d '\r' | grep -q '^package:'
      }

      perm_granted() {
        local pkg="$1"
        local perm="$2"
        if run_adb shell dumpsys package "$pkg" 2>/dev/null | tr -d '\r' | grep -Eq "''${perm}: granted=true"; then
          printf 'granted'
        else
          printf 'denied'
        fi
      }

      appop_mode() {
        local pkg="$1"
        local op="$2"
        local raw
        raw="$(run_adb shell cmd appops get "$pkg" "$op" 2>/dev/null | tr -d '\r' | head -n 1 || true)"
        if [ -z "$raw" ]; then
          printf 'unknown'
        else
          printf '%s' "$raw"
        fi
      }

      apk_status="skipped"
      if [ -n "$apk_path" ]; then
        echo "Installing APK: $apk_path" >&2
        run_adb install -r -t "$apk_path" >&2
        apk_status="installed ($apk_path)"
      fi

      has_rhubarb=0
      has_chompy=0
      has_tailscale=0
      has_rexbridge=0

      is_installed "dev.jwise.rhubarb" && has_rhubarb=1 || true
      is_installed "com.jeffarese.chompy" && has_chompy=1 || true
      is_installed "com.tailscale.ipn" && has_tailscale=1 || true
      is_installed "ch.onixresearch.rexbridge" && has_rexbridge=1 || true

      # Android 16 Live Updates (promoted notifications)
      if [ "$has_rhubarb" -eq 1 ]; then
        run_adb shell cmd appops set dev.jwise.rhubarb POST_PROMOTED_NOTIFICATIONS allow >/dev/null
      fi
      if [ "$has_rexbridge" -eq 1 ]; then
        run_adb shell cmd appops set ch.onixresearch.rexbridge POST_PROMOTED_NOTIFICATIONS allow >/dev/null
      fi

      # Doze whitelist
      whitelist_pkgs=()
      [ "$has_rhubarb" -eq 1 ] && whitelist_pkgs+=(dev.jwise.rhubarb)
      [ "$has_chompy" -eq 1 ] && whitelist_pkgs+=(com.jeffarese.chompy)
      [ "$has_tailscale" -eq 1 ] && whitelist_pkgs+=(com.tailscale.ipn)
      [ "$has_rexbridge" -eq 1 ] && whitelist_pkgs+=(ch.onixresearch.rexbridge)
      for pkg in "''${whitelist_pkgs[@]}"; do
        run_adb shell dumpsys deviceidle whitelist "+''${pkg}" >/dev/null
      done

      # Runtime permissions
      if [ "$has_rhubarb" -eq 1 ]; then
        run_adb shell pm grant dev.jwise.rhubarb android.permission.CAMERA 2>/dev/null || true
      fi

      qs_tile="custom(ch.onixresearch.rexbridge/.FleetTileService)"
      qs_status="n/a (not installed)"
      if [ "$has_rexbridge" -eq 1 ]; then
        run_adb shell pm grant ch.onixresearch.rexbridge android.permission.POST_NOTIFICATIONS 2>/dev/null || true
        run_adb shell pm grant ch.onixresearch.rexbridge android.permission.RECORD_AUDIO 2>/dev/null || true

        current_tiles="$(run_adb shell settings get secure sysui_qs_tiles 2>/dev/null | tr -d '\r\n' || true)"
        if [ -z "$current_tiles" ] || [ "$current_tiles" = "null" ]; then
          run_adb shell settings put secure sysui_qs_tiles "default,''${qs_tile}"
          qs_status="added (with default tiles)"
        else
          case ",''${current_tiles}," in
            *",''${qs_tile},"*)
              qs_status="present"
              ;;
            *)
              run_adb shell settings put secure sysui_qs_tiles "''${current_tiles},''${qs_tile}"
              qs_status="appended"
              ;;
          esac
        fi
      fi

      assistant_action="unchanged"
      if [ "$set_assistant" -eq 1 ]; then
        if [ "$has_rexbridge" -ne 1 ]; then
          echo "onix-pixel-sync: --set-assistant requested, but ch.onixresearch.rexbridge is not installed" >&2
          exit 1
        fi
        run_adb shell cmd role add-role-holder android.app.role.ASSISTANT ch.onixresearch.rexbridge >/dev/null 2>&1 || true
        run_adb shell settings put secure assistant "ch.onixresearch.rexbridge/.AssistActivity"
        assistant_action="set"
      fi

      model="$(run_adb shell getprop ro.product.model 2>/dev/null | tr -d '\r\n' || true)"
      whitelist_dump="$(run_adb shell dumpsys deviceidle whitelist 2>/dev/null | tr -d '\r' || true)"
      assistant_now="$(run_adb shell settings get secure assistant 2>/dev/null | tr -d '\r\n' || true)"

      in_doze_whitelist() {
        local pkg="$1"
        if printf '%s\n' "$whitelist_dump" | grep -Eq "(^|,| )''${pkg}(,|$)"; then
          printf 'yes'
        else
          printf 'no'
        fi
      }

      printf 'onix-pixel-sync summary\n'
      printf '  device:    %s (%s) [%s]\n' "$device" "''${model:-unknown}" "$transport_label"
      printf '  apk:       %s\n' "$apk_status"

      if [ "$has_rhubarb" -eq 1 ]; then
        printf '  rhubarb:   installed | doze=%s | camera=%s | promoted=[%s]\n' \
          "$(in_doze_whitelist dev.jwise.rhubarb)" \
          "$(perm_granted dev.jwise.rhubarb android.permission.CAMERA)" \
          "$(appop_mode dev.jwise.rhubarb POST_PROMOTED_NOTIFICATIONS)"
      else
        printf '  rhubarb:   not installed\n'
      fi

      if [ "$has_chompy" -eq 1 ]; then
        printf '  chompy:    installed | doze=%s\n' "$(in_doze_whitelist com.jeffarese.chompy)"
      else
        printf '  chompy:    not installed\n'
      fi

      if [ "$has_tailscale" -eq 1 ]; then
        printf '  tailscale: installed | doze=%s\n' "$(in_doze_whitelist com.tailscale.ipn)"
      else
        printf '  tailscale: not installed\n'
      fi

      if [ "$has_rexbridge" -eq 1 ]; then
        printf '  rexbridge: installed | doze=%s | notif=%s | mic=%s | promoted=[%s]\n' \
          "$(in_doze_whitelist ch.onixresearch.rexbridge)" \
          "$(perm_granted ch.onixresearch.rexbridge android.permission.POST_NOTIFICATIONS)" \
          "$(perm_granted ch.onixresearch.rexbridge android.permission.RECORD_AUDIO)" \
          "$(appop_mode ch.onixresearch.rexbridge POST_PROMOTED_NOTIFICATIONS)"
      else
        printf '  rexbridge: not installed\n'
      fi

      printf '  qs_tile:   %s\n' "$qs_status"
      printf '  assistant: %s (%s)\n' "''${assistant_now:-unset}" "$assistant_action"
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
    };
    description = "Rex-to-Niri bridge package, shared with Noctalia plugin and cockpit wiring.";
  };

  config = {
    home.packages = [
      rexNiri
      rexAwayNotify
      adbIroh
      onixPixelSync
    ]
    ++ lib.optional isAspen3 adbIrohServe;

    home.sessionVariables = {
      REX_NIRI_TERMINAL = config.apps.terminal.command;
      REX_NIRI_ALLOW_REMOTE_OPEN = trustedRemoteOpenHosts;
      REX_NIRI_PORT_MESH_PORT = portMeshPort;
      REX_NIRI_PORT_MESH_BASE_URL = portMeshBaseUrl;
      REX_NIRI_IROH_GROUP = "bots.liquid";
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

      rex-niri-daemon = lib.mkIf (!isBrittonDesktop) {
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
            "REX_NIRI_PORT_MESH_BASE_URL=${portMeshBaseUrl}"
            "REX_NIRI_IROH_GROUP=bots.liquid"
            "REX_NIRI_KILN_URL=${kilnUrl}"
            "REX_NIRI_SPEACHES_URL=${speachesUrl}"
            "REX_NIRI_SPEACHES_MODEL=${speachesModel}"
          ]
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
