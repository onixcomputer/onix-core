# britton-air's HUD helpers and palettes (paired with OmniWM's built-in
# workspace bar and native macOS menu bar):
#
#   fleet-cockpit-macos      bounded attention report (queries omniwmctl)
#   onix-deck-pending-macos  the pending Decision Cards as onix-deck counts
#                            them (valid, unarchived, unsnoozed), shared by the
#                            cockpit, the Flow Shield and the palette
#   onix-jump-macos          choose/fzf palette over OmniWM windows, sessions,
#                            repos, Kiln and Decision Cards
#   onix-deck-macos          the same palette limited to what is pending
#   onix-flow-macos          Flow Shield on/off/toggle/status
#   onix-doctor              the fleet health check (base profile's fleet-cli)
#
# Flow Shield and Decision Cards share aspen3's files under
# ~/.local/state/onix-flow and ~/.local/state/onix-deck. keymap-macos.nix binds
# onix-jump-macos (Option+/) and onix-flow-macos toggle (Option+Shift+F).
#
# r[impl onix.britton-air.twin-hud]
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  system = pkgs.stdenv.hostPlatform.system;
  kiln = import ../../modules/kiln-fleet/lib.nix {
    inherit lib;
    inherit (inputs) self;
  };
  omniwm = config.onix.omniwm.package;
  onix-offload = config.onix.liquidCompute.package;
  rex = inputs.rex.packages.${system}.rex;
  kittyApp = "${pkgs.kitty}/Applications/kitty.app";
  rexNiri = pkgs.callPackage ../../pkgs/rex-niri {
    defaultTerminal = kittyApp;
    extraSuffixDeps = [
      omniwm
      pkgs.kitty
      rex
    ];
  };
  trustedRemoteOpenHosts = "aspen3,britton-desktop,aspen1,aspen2,britton-mac-pro,cproof-brittonr";
  onixMeshContinuityPort = "18090";
  onixMeshIrohPort = 9436;
  onixMeshDataspacePort = "onix.mesh.continuity.dataspace.v1";
  onixMeshContinuityUrl = "http://127.0.0.1:${onixMeshContinuityPort}";
  onixMeshPeerIrohUrls = lib.mapAttrsToList (
    peerHost: addr:
    "iroh://${kiln.irohEndpointIds.${peerHost}}@${addr}:${toString onixMeshIrohPort}"
  ) kiln.lanAddresses;
  onixMeshPeersCsv = lib.concatStringsSep "," onixMeshPeerIrohUrls;
  legacySshTunnelsEnabled =
    config.onix.airHud.legacySshTunnels.enable
    || (config.onix.rex.legacySshBridge.enable or false);
  onixMeshContinuityMode = if legacySshTunnelsEnabled then "legacy-ssh" else "dataspace";
  portMeshPort = onixMeshContinuityPort;
  portMeshBaseUrl =
    if (config.onix.rex.legacyPortMeshBaseUrl or null) != null then
      config.onix.rex.legacyPortMeshBaseUrl
    else
      onixMeshContinuityUrl;
  # Use Tailnet endpoints when roaming Tailscale Serve is enabled so the laptop
  # works off the Aspen LAN; fall back to direct-LAN RFC1918 only when disabled.
  useTailnetEndpoints = config.onix.rex.legacyTailscaleServe.enable or true;
  kilnUrl =
    if useTailnetEndpoints then
      kiln.serverUrl
    else
      "http://${kiln.coordinatorLanAddress}:${toString kiln.port}";
  # Speaches on britton-desktop was removed in 680b84c3; match the Linux fleet's
  # OpenAI-compatible Whisper STT backend on aspen3's Lemonade server.
  speachesUrl =
    if useTailnetEndpoints then
      "http://aspen3-1.bison-tailor.ts.net:13305"
    else
      "http://192.168.1.132:13305";
  speachesModel = "Whisper-Large-v3-Turbo";
  idleDisownThresholdSeconds = 90;
  userHome = "/Users/brittonr";
  daemonPath = lib.concatStringsSep ":" [
    (lib.makeBinPath [
      omniwm
      pkgs.choose-gui
      pkgs.herdr
      pkgs.kitty
      rex
      rexNiri
    ])
    # Keep system /usr/bin/ssh ahead of any Nix store openssh so macOS Local
    # Network privacy permits LaunchAgent SSH tunnels to .local hosts.
    "/usr/bin"
    "/bin"
    "/usr/sbin"
    "/sbin"
    "/etc/profiles/per-user/brittonr/bin"
    "/run/current-system/sw/bin"
  ];

  # Kiln's `kiln` Herdr session runs on every agent host that has slots.
  fleetHerdr = lib.genAttrs (lib.filter (host: kiln.agents.${host} != [ ]) kiln.agentHosts) (
    host: "brittonr@${host}"
  );
  pairs =
    attrs: lib.concatStringsSep " " (lib.mapAttrsToList (name: value: "${name}=${value}") attrs);

  onix-deck-pending-macos = pkgs.writeShellApplication {
    name = "onix-deck-pending-macos";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = builtins.readFile ./hud/onix-deck-pending-macos.sh;
  };

  fleet-cockpit-macos = pkgs.writeShellApplication {
    name = "fleet-cockpit-macos";
    runtimeInputs = [
      omniwm
      onix-offload
      pkgs.coreutils
      pkgs.curl
      pkgs.findutils
      pkgs.jq
      onix-deck-pending-macos
    ];
    text = ''
      export KILN_FLEET_SERVER="''${KILN_FLEET_SERVER:-${kilnUrl}}"
    ''
    + builtins.readFile ./hud/fleet-cockpit-macos.sh;
  };

  onix-jump-macos = pkgs.writeShellApplication {
    name = "onix-jump-macos";
    runtimeInputs = [
      omniwm
      pkgs.choose-gui
      pkgs.coreutils
      pkgs.curl
      pkgs.findutils
      pkgs.fzf
      pkgs.gawk
      pkgs.herdr
      pkgs.jq
      onix-deck-pending-macos
      rex
      rexNiri
    ];
    text = ''
      export ONIX_JUMP_KITTY_APP="''${ONIX_JUMP_KITTY_APP:-${pkgs.kitty}/Applications/kitty.app}"
      export ONIX_FLEET_HERDR="''${ONIX_FLEET_HERDR:-${pairs fleetHerdr}}"
      export KILN_FLEET_SERVER="''${KILN_FLEET_SERVER:-${kilnUrl}}"
      export KILN_CONSOLE_URL="''${KILN_CONSOLE_URL:-${kilnUrl}}"
    ''
    + builtins.readFile ./hud/onix-jump-macos.sh;
  };

  onix-deck-macos = pkgs.writeShellApplication {
    name = "onix-deck-macos";
    runtimeInputs = [ onix-jump-macos ];
    text = ''exec onix-jump-macos --deck "$@"'';
  };

  onix-flow-macos = pkgs.writeShellApplication {
    name = "onix-flow-macos";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      onix-deck-pending-macos
    ];
    text = builtins.readFile ./hud/onix-flow-macos.sh;
  };

  # Release Rex pane ownership once when macOS HID idle crosses 90s so
  # stepping away from britton-air never clamps Pixel Fold PTY widths.
  rex-idle-disown-macos = pkgs.writeShellApplication {
    name = "rex-idle-disown-macos";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
      rex
      rexNiri
    ];
    text = ''
      state_dir="''${XDG_STATE_HOME:-$HOME/.local/state}/rex-niri"
      marker="$state_dir/idle-disowned"

      # Drain ioreg: exiting awk early sends SIGPIPE to ioreg and aborts
      # this pipefail-enabled agent before it can disown or clear the marker.
      idle_ns="$(/usr/sbin/ioreg -r -c IOHIDSystem | awk '/"HIDIdleTime"/ && !seen++ {print $NF}')"
      case "$idle_ns" in
        "" | *[!0-9]*) exit 0 ;;
      esac

      idle_secs=$((idle_ns / 1000000000))
      if [ "$idle_secs" -gt ${toString idleDisownThresholdSeconds} ]; then
        if [ ! -f "$marker" ]; then
          mkdir -p "$state_dir"
          if rex-niri disown-all; then
            : > "$marker"
          fi
        fi
      else
        rm -f "$marker"
      fi
    '';
  };

  # fleet-cli.nix evaluates fleet.ncl with the host's own wasm plugins, which
  # the laptop's Nix cannot run; britton-air is always evaluated on
  # britton-desktop (AGENTS.md), so hand it the evaluator's plugins as
  # keymap-macos.nix does.
  fleetCli =
    {
      inputs,
      lib,
      pkgs,
      ...
    }:
    import ../../inventory/home-profiles/brittonr/base/fleet-cli.nix {
      inherit lib pkgs;
      inputs = inputs // {
        self = inputs.self // {
          packages = inputs.self.packages // {
            ${system} = inputs.self.packages.${system} // {
              inherit (inputs.self.packages.x86_64-linux) wasm-plugins;
            };
          };
        };
      };
    };
in
{
  options.onix.airHud = {
    legacySshTunnels.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Opt-in compatibility flag re-enabling the legacy `rex-fleet-tunnels`
        SSH tunnel LaunchAgent on macOS. Defaults to `false` under `onix-mesh`
        Aspen Dataspace continuity (`http://127.0.0.1:18090`,
        `ONIX_MESH_CONTINUITY_MODE=dataspace`).
      '';
    };

    packages = lib.mkOption {
      type = lib.types.attrsOf lib.types.package;
      internal = true;
      readOnly = true;
      default = {
        inherit
          fleet-cockpit-macos
          onix-deck-macos
          onix-deck-pending-macos
          onix-flow-macos
          onix-jump-macos
          ;
        rex-niri = rexNiri;
      };
      description = "HUD helper packages, shared with the OmniWM key bindings.";
    };
  };

  config = {
    # Restore the native macOS menu bar now that SketchyBar is retired in favor
    # of OmniWM's built-in workspace bar positioned below the menu bar.
    system.defaults.NSGlobalDomain._HIHideMenuBar = false;

    home-manager.users.brittonr = {
      # Ambient context (`onix-ctx`, `onix-ask`, `onix-taste`) and its
      # taste-distill workflow, as on every brittonr profile; the module's
      # systemd timer stays Linux-only.
      imports = [
        fleetCli
        ../../inventory/home-profiles/brittonr/base/ambient-context.nix
      ];
      home.packages = lib.attrValues config.onix.airHud.packages;

      xdg.configFile."kitty/kitty.conf".text = ''
        # macOS + OmniWM + Rex fleet terminal ergonomics
        macos_quit_when_last_window_closed yes
        confirm_os_window_close 0
        macos_option_as_alt yes
        macos_titlebar_color #0d1117
        enable_audio_bell no
        clipboard_control write-clipboard write-primary read-clipboard-ask
        copy_on_select yes
        background #0d1117
        foreground #e6edf3
        cursor #58a6ff
        selection_background #1f6feb
        selection_foreground #ffffff
        font_size 13.0
        window_padding_width 4
      '';

      home.sessionVariables = {
        REX_NIRI_TERMINAL = kittyApp;
        REX_NIRI_ALLOW_REMOTE_OPEN = trustedRemoteOpenHosts;
        REX_NIRI_PORT_MESH_PORT = portMeshPort;
        REX_NIRI_PORT_MESH_BASE_URL = portMeshBaseUrl;
        ONIX_MESH_CONTINUITY_MODE = onixMeshContinuityMode;
        ONIX_MESH_DATASPACE_PORT = onixMeshDataspacePort;
        ONIX_MESH_CONTINUITY_URL = onixMeshContinuityUrl;
        ONIX_MESH_PEERS = onixMeshPeersCsv;
        REX_NIRI_LEGACY_SSH_TUNNELS = if legacySshTunnelsEnabled then "1" else "0";
      };

      # Retired by default in favor of `onix-mesh` Aspen Dataspace continuity.
      launchd.agents.rex-fleet-tunnels = {
        enable = legacySshTunnelsEnabled;
        config = {
          ProgramArguments = [
            (lib.getExe' rexNiri "rex-niri")
            "tunnels"
          ];
          RunAtLoad = true;
          KeepAlive = true;
          ThrottleInterval = 5;
          WorkingDirectory = userHome;
          EnvironmentVariables = {
            HOME = userHome;
            PATH = daemonPath;
            ONIX_MESH_CONTINUITY_MODE = "legacy-ssh";
            REX_NIRI_LEGACY_SSH_TUNNELS = "1";
          };
          StandardOutPath = "${userHome}/Library/Logs/rex-fleet-tunnels.log";
          StandardErrorPath = "${userHome}/Library/Logs/rex-fleet-tunnels.err.log";
        };
      };

      launchd.agents.rex-niri-daemon = {
        enable = true;
        config = {
          ProgramArguments = [
            (lib.getExe' rexNiri "rex-niri")
            "daemon"
          ];
          RunAtLoad = true;
          KeepAlive = true;
          ThrottleInterval = 3;
          WorkingDirectory = userHome;
          EnvironmentVariables = {
            HOME = userHome;
            PATH = daemonPath;
            REX_NIRI_TERMINAL = kittyApp;
            REX_NIRI_ALLOW_REMOTE_OPEN = trustedRemoteOpenHosts;
            REX_NIRI_PORT_MESH_PORT = portMeshPort;
            REX_NIRI_PORT_MESH_BASE_URL = portMeshBaseUrl;
            ONIX_MESH_CONTINUITY_MODE = onixMeshContinuityMode;
            ONIX_MESH_DATASPACE_PORT = onixMeshDataspacePort;
            ONIX_MESH_CONTINUITY_URL = onixMeshContinuityUrl;
            ONIX_MESH_PEERS = onixMeshPeersCsv;
            REX_NIRI_LEGACY_SSH_TUNNELS = if legacySshTunnelsEnabled then "1" else "0";
            REX_NIRI_KILN_URL = kilnUrl;
            REX_NIRI_SPEACHES_URL = speachesUrl;
            REX_NIRI_SPEACHES_MODEL = speachesModel;
          };
          StandardOutPath = "${userHome}/Library/Logs/rex-niri-daemon.log";
          StandardErrorPath = "${userHome}/Library/Logs/rex-niri-daemon.err.log";
        };
      };

      launchd.agents.rex-idle-disown = {
        enable = true;
        config = {
          ProgramArguments = [ (lib.getExe rex-idle-disown-macos) ];
          StartInterval = 30;
          RunAtLoad = false;
          WorkingDirectory = userHome;
          EnvironmentVariables = {
            HOME = userHome;
            PATH = daemonPath;
          };
          StandardOutPath = "${userHome}/Library/Logs/rex-idle-disown.log";
          StandardErrorPath = "${userHome}/Library/Logs/rex-idle-disown.err.log";
        };
      };
    };
  };
}
