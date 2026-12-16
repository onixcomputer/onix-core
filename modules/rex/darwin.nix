{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  rex = inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;
  username = config.system.primaryUser;
  inherit (config.users.users.${username}) home;

  tailscaleAppBin = "/Applications/Tailscale.app/Contents/MacOS/Tailscale";
  tailscaleServePort = 7443;
  # Standalone macOS Tailscale.app runs its Network Extension sandboxed, so:
  # 1. `rex --extra-listen tailnet-serve://...` fails dialing `/var/run/tailscaled.socket`
  #    (macsys exposes LocalAPI over loopback TCP via `/Library/Tailscale/ipnport`).
  # 2. `io.tailscale.ipn.macsys.network-extension` rejects `unix:` serve targets
  #    with `connect: operation not permitted` (HTTP 502).
  # Bind Rex's extra listener to a loopback-only HTTP port and expose it via
  # Tailscale Serve on tailnet-only HTTPS :7443 instead.
  tailscaleServeLocalPort = 17443;
  portMeshBaseUrl = "https://britton-desktop.bison-tailor.ts.net:7444";

  rexOpenMesh = pkgs.writeShellApplication {
    name = "rex-open-mesh";
    runtimeInputs = [
      pkgs.coreutils
      rex
    ];
    text = ''
      if [ "$#" -lt 1 ]; then
        echo "Usage: rex-open-mesh <url-or-path> [...]" >&2
        exit 1
      fi

      in_rex=0
      if [ -n "''${REX_SESSION:-}" ] || [ -n "''${REX_BLOCK:-}" ]; then
        in_rex=1
      fi

      base_url="''${REX_NIRI_PORT_MESH_BASE_URL:-${portMeshBaseUrl}}"
      base_url="''${base_url%/}"

      short_host="''${REX_OPEN_MESH_HOST:-$(uname -n | tr '[:upper:]' '[:lower:]')}"
      short_host="''${short_host%%.*}"
      case "$short_host" in
        brittonrs-macbook-air) short_host="britton-air" ;;
        "") short_host="local" ;;
      esac

      rewrite_url() {
        local url="$1"
        local port rest suffix
        shopt -s nocasematch
        if [[ "$url" =~ ^https?://(localhost|127\.0\.0\.1|\[::1\]):([0-9]+)([/?#].*)?$ ]]; then
          shopt -u nocasematch
          port="''${BASH_REMATCH[2]}"
          rest="''${BASH_REMATCH[3]:-}"
          if [[ "$port" != 0* ]] && [ "$port" -ge 1 ] && [ "$port" -le 65535 ]; then
            if [ -z "$rest" ]; then
              suffix="/"
            elif [[ "$rest" == /* ]]; then
              suffix="$rest"
            else
              suffix="/''${rest}"
            fi
            printf '%s/p/%s/%s%s\n' "$base_url" "$short_host" "$port" "$suffix"
            return 0
          fi
        else
          shopt -u nocasematch
        fi
        printf '%s\n' "$url"
      }

      if [ "$in_rex" -eq 1 ]; then
        rewritten_args=()
        for arg in "$@"; do
          rewritten_args+=("$(rewrite_url "$arg")")
        done
        exec rex open "''${rewritten_args[@]}"
      fi

      exec /usr/bin/open "$@"
    '';
  };

  # Keep the signed GUI intact. The Nix CLI and the existing user LaunchAgent
  # own the server; the app connects to the same personal socket.
  rexApp = pkgs.stdenvNoCC.mkDerivation {
    pname = "rex-app";
    version = "1.0.0-2275";
    src = pkgs.fetchurl {
      url = "https://dl.superlogical.com/public/rex-app/stable/Rex-1.0.0-2275.dmg";
      hash = "sha256-bDkZ7sG1zKglqY/LvMSTadlmOuCRzz7IHbShTUCkbb0=";
    };
    nativeBuildInputs = [ pkgs.undmg ];
    sourceRoot = ".";
    dontFixup = true;
    installPhase = ''
      mkdir -p "$out/Applications"
      cp -R Rex.app "$out/Applications/"
    '';
  };

  # Use Rex's registry for the CLI, native client, and both OmniWM palettes.
  # Seed SSH only for tailnet machines and the LAN Sparks. The inventory
  # also contains local and retired guests that aren't remote work hosts.
  machines = inputs.self.lib.machines;
  sshHostKeys = import ../../lib/ssh-host-keys.nix { inherit lib; };
  sparks = lib.filterAttrs (name: _: machines.hasTag name "kindling-spark") machines.definitions;
  directPeers = lib.filterAttrs (
    name: m:
    lib.hasSuffix "-linux" m.system
    && machines.hasTag name "tailnet-brittonr"
    && !(httpsPeers ? ${name})
    && !(sessionPeers ? ${name})
  ) machines.definitions;
  sshPeers = directPeers // sparks;

  # A plain ssh -N does not start a logind session for the Sparks' user
  # sockets. The Mac Pro's operator key also disallows -L. Use a fixed SSH
  # command, never an interactive root shell or a network listener. Drop to
  # the shared server's uid *before* opening its 0600 socket.
  sessionPeers =
    (lib.mapAttrs (_: _: {
      user = username;
      command = ''exec nc -N -U "$XDG_RUNTIME_DIR/rex/server.sock"'';
    }) sparks)
    // {
      britton-mac-pro = {
        user = "root";
        command = "exec runuser -u rex -- nc -N -U /run/rex/server.sock";
      };
    };

  socketDir = "${home}/Library/Caches/rex-niri/rex-fleet";
  socketPath = name: "${socketDir}/${name}.sock";
  sessionAgent =
    name: peer:
    let
      transport = pkgs.writeShellScript "rex-connect-${name}" ''
        exec /usr/bin/ssh -T -o BatchMode=yes -o StrictHostKeyChecking=yes \
          -o ConnectTimeout=5 -o ClearAllForwardings=yes \
          ${lib.escapeShellArg "${peer.user}@${name}"} ${lib.escapeShellArg peer.command}
      '';
      listen = pkgs.writeShellScript "rex-listen-${name}" ''
        umask 077
        /bin/mkdir -p ${lib.escapeShellArg socketDir} || exit 1
        exec ${lib.getExe pkgs.socat} \
          ${lib.escapeShellArg "UNIX-LISTEN:${socketPath name},mode=0600,unlink-early,fork"} \
          EXEC:${transport}
      '';
    in
    lib.nameValuePair "rex-connect-${name}" {
      serviceConfig = {
        Label = "org.nixos.rex-connect-${name}";
        ProgramArguments = waitAndExec (lib.escapeShellArg listen);
        EnvironmentVariables = {
          HOME = home;
          PATH = rexPath;
        };
        RunAtLoad = true;
        KeepAlive = true;
        ThrottleInterval = 5;
        StandardErrorPath = "${home}/Library/Logs/rex-connect-${name}.err.log";
      };
    };

  httpsPeers = {
    britton-desktop = "https://britton-desktop.bison-tailor.ts.net:${toString tailscaleServePort}";
    aspen1 = "https://aspen1.bison-tailor.ts.net:${toString tailscaleServePort}";
    aspen2 = "https://aspen2-1.bison-tailor.ts.net:${toString tailscaleServePort}";
    aspen3 = "https://aspen3-1.bison-tailor.ts.net:${toString tailscaleServePort}";
    instantfill-vm = "https://instantfill-vm.bison-tailor.ts.net";
  };
  fleetEndpoints =
    httpsPeers
    // lib.mapAttrs (name: _: "ssh://${username}@${name}") directPeers
    // lib.mapAttrs (name: _: "unix://${socketPath name}") sessionPeers
    // {
      cproof-brittonr = "ssh://brittonr@cproof-brittonr/Users/brittonr/Library/Application%20Support/rex/server.sock";
    };

  rexPath = lib.concatStringsSep ":" [
    "/etc/profiles/per-user/${username}/bin"
    "/run/current-system/sw/bin"
    "/usr/bin"
    "/bin"
    "/usr/sbin"
    "/sbin"
  ];

  # Wrap every launchd entry that execs a /nix/store path with wait4path so
  # boot-time launches wait for the /nix APFS volume instead of failing with
  # EX_CONFIG (78: Missing executable detected).
  waitAndExec = cmd: [
    "/bin/sh"
    "-c"
    "/bin/wait4path /nix/store && exec ${cmd}"
  ];

  rexTailscaleServe = pkgs.writeShellApplication {
    name = "rex-tailscale-serve-macos";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      tailscale_bin=${lib.escapeShellArg tailscaleAppBin}
      if [ ! -x "$tailscale_bin" ]; then
        echo "rex-tailscale-serve: $tailscale_bin is not installed" >&2
        exit 1
      fi

      # Tailscale.app shares one binary for GUI and CLI and checks TERM/SHLVL
      # to select CLI mode; without them under launchd it fails with CLIError 3.
      export TERM="''${TERM:-dumb}"
      export SHLVL="''${SHLVL:-1}"

      for _ in $(seq 1 30); do
        if "$tailscale_bin" status --peers=false --json 2>/dev/null \
          | jq -e '.BackendState == "Running"' >/dev/null 2>&1; then
          "$tailscale_bin" serve --bg --https=${toString tailscaleServePort} \
            "http://127.0.0.1:${toString tailscaleServeLocalPort}"
          exit 0
        fi
        sleep 1
      done

      echo "rex-tailscale-serve: Tailscale.app is not running after 30s" >&2
      exit 1
    '';
  };

  rexHostsSeed = pkgs.writeShellApplication {
    name = "rex-hosts-seed-macos";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      rex
    ];
    text = ''
      hosts_json=""
      for _ in $(seq 1 30); do
        if hosts_json="$(rex --autostart=false --timeout 3s hosts list --json 2>/dev/null)"; then
          break
        fi
        sleep 1
      done

      if [ -z "$hosts_json" ]; then
        echo "rex-hosts-seed: rex hosts list did not succeed within 30s" >&2
        exit 1
      fi

      seed_host() {
        local label="$1"
        local endpoint="$2"

        if printf '%s\n' "$hosts_json" | jq -e --arg label "$label" '
          any(((.hosts // [])[] | (.host // .)); (.label // "" | ascii_downcase) == ($label | ascii_downcase))
        ' >/dev/null; then
          if ! printf '%s\n' "$hosts_json" | jq -e --arg label "$label" --arg ep "$endpoint" '
            any(((.hosts // [])[] | (.host // .));
              ((.label // "" | ascii_downcase) == ($label | ascii_downcase))
              and (((.endpoints // []) | index($ep)) != null)
            )
          ' >/dev/null; then
            local -a args=(--endpoint "$endpoint")
            local existing
            while IFS= read -r existing; do
              if [ -n "$existing" ] && [ "$existing" != "$endpoint" ]; then
                args+=(--endpoint "$existing")
              fi
            done < <(printf '%s\n' "$hosts_json" | jq -r --arg label "$label" '
              ((.hosts // [])[] | (.host // .))
              | select((.label // "" | ascii_downcase) == ($label | ascii_downcase))
              | (.endpoints // [])[]
            ')
            rex --autostart=false --timeout 5s hosts edit "$label" "''${args[@]}"
          fi
        else
          rex --autostart=false --timeout 5s hosts add "$label" "$endpoint"
        fi
      }

      ${lib.concatStringsSep "\n" (
        lib.mapAttrsToList (
          label: endpoint: "seed_host ${lib.escapeShellArg label} ${lib.escapeShellArg endpoint}"
        ) fleetEndpoints
      )}
    '';
  };
in
{
  # r[impl onix.rex.mac-server]
  environment.systemPackages = [
    rex
    rexApp
    rexOpenMesh
  ];

  programs.ssh.knownHosts = lib.mapAttrs (name: _: {
    hostNames = [ name ];
    publicKey = sshHostKeys.requirePublicKey name;
  }) sshPeers;
  home-manager.users.${username}.programs.ssh.settings = lib.mapAttrs (
    name: m:
    {
      HostName = lib.last (lib.splitString "@" m.deploy.targetHost);
      HostKeyAlias = name;
      User = username;
      IdentityFile = "~/.ssh/framework";
      IdentitiesOnly = true;
      StrictHostKeyChecking = "yes";
      ConnectTimeout = 5;
      ServerAliveInterval = 15;
      ServerAliveCountMax = 3;
    }
    // lib.optionalAttrs (sparks ? ${name}) {
      ProxyJump = "britton-desktop";
      ControlMaster = "auto";
      ControlPath = "~/.ssh/cm-%r@%h:%p";
      ControlPersist = "10m";
    }
  ) sshPeers;

  # Run Rex in the user's Aqua launchd domain (instead of a system LaunchDaemon
  # with UserName) so boot does not race /nix mount (EX_CONFIG 78) and Rex
  # sessions can reach macOS GUI/Keychain/OmniWM/Tailscale user services.
  launchd.user.agents = lib.mapAttrs' sessionAgent sessionPeers // {
    rex.serviceConfig = {
      Label = "org.nixos.rex";
      ProgramArguments = waitAndExec (
        lib.concatStringsSep " " [
          (lib.escapeShellArg (lib.getExe rex))
          "server"
          "run"
          "--config"
          (lib.escapeShellArg "${./init.lua}")
          "--extra-listen"
          (lib.escapeShellArg "http://127.0.0.1:${toString tailscaleServeLocalPort}")
          "--allow-anonymous"
        ]
      );
      EnvironmentVariables = {
        HOME = home;
        PATH = rexPath;
        REX_TERM = "xterm-256color";
        REX_NIRI_PORT_MESH_BASE_URL = portMeshBaseUrl;
        BROWSER = "rex-open-mesh";
      };
      WorkingDirectory = home;
      RunAtLoad = true;
      KeepAlive = true;
      ThrottleInterval = 5;
      StandardOutPath = "${home}/Library/Logs/rex.log";
      StandardErrorPath = "${home}/Library/Logs/rex.err.log";
    };

    rex-tailscale-serve.serviceConfig = {
      Label = "org.nixos.rex-tailscale-serve";
      ProgramArguments = waitAndExec (lib.escapeShellArg (lib.getExe rexTailscaleServe));
      EnvironmentVariables = {
        HOME = home;
        PATH = rexPath;
        TERM = "dumb";
        SHLVL = "1";
      };
      WorkingDirectory = home;
      RunAtLoad = true;
      KeepAlive.SuccessfulExit = false;
      ThrottleInterval = 30;
      StandardOutPath = "${home}/Library/Logs/rex-tailscale-serve.log";
      StandardErrorPath = "${home}/Library/Logs/rex-tailscale-serve.err.log";
    };

    rex-hosts-seed.serviceConfig = {
      Label = "org.nixos.rex-hosts-seed";
      ProgramArguments = waitAndExec (lib.escapeShellArg (lib.getExe rexHostsSeed));
      EnvironmentVariables = {
        HOME = home;
        PATH = rexPath;
      };
      WorkingDirectory = home;
      RunAtLoad = true;
      KeepAlive.SuccessfulExit = false;
      ThrottleInterval = 30;
      StandardOutPath = "${home}/Library/Logs/rex-hosts-seed.log";
      StandardErrorPath = "${home}/Library/Logs/rex-hosts-seed.err.log";
    };
  };
}
