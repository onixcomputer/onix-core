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
    ];

    home.sessionVariables = {
      REX_NIRI_TERMINAL = config.apps.terminal.command;
      REX_NIRI_ALLOW_REMOTE_OPEN = trustedRemoteOpenHosts;
      REX_NIRI_PORT_MESH_PORT = portMeshPort;
      REX_NIRI_IROH_GROUP = "bots.liquid";
    }
    // lib.optionalAttrs isAspen3 {
      REX_NIRI_PORT_MESH_BASE_URL = portMeshBaseUrl;
    };

    systemd.user.services.rex-fleet-tunnels = {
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

    systemd.user.services.rex-niri-daemon = {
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
  };
}
