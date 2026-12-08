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
  portMeshBaseUrl = "https://aspen3-1.bison-tailor.ts.net:7444";

  fleetEndpoints = {
    britton-desktop = "https://britton-desktop.bison-tailor.ts.net:${toString tailscaleServePort}";
    aspen1 = "https://aspen1.bison-tailor.ts.net:${toString tailscaleServePort}";
    aspen2 = "https://aspen2-1.bison-tailor.ts.net:${toString tailscaleServePort}";
    aspen3 = "https://aspen3-1.bison-tailor.ts.net:${toString tailscaleServePort}";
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
  environment.systemPackages = [ rex ];

  # Run Rex in the user's Aqua launchd domain (instead of a system LaunchDaemon
  # with UserName) so boot does not race /nix mount (EX_CONFIG 78) and Rex
  # sessions can reach macOS GUI/Keychain/OmniWM/Tailscale user services.
  launchd.user.agents = {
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
