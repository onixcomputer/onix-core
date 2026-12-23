{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  rex = inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;
  nuBin = lib.getExe pkgs.nushell;
  rexBin = lib.getExe rex;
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

  # Multi-peer `onix-mesh` Aspen Dataspace continuity over direct-LAN Iroh QUIC
  # (:9436), retiring the hardcoded `britton-desktop:7444` SPOF. Local HTTP
  # continuity stays strictly loopback (`http://127.0.0.1:18090`).
  fleet = import ../kiln-fleet/lib.nix {
    inherit lib;
    inherit (inputs) self;
  };
  onixMeshContinuityPort = 18090;
  onixMeshIrohPort = 9436;
  localContinuityUrl = "http://127.0.0.1:${toString onixMeshContinuityPort}";
  onixMeshPeerIrohUrls = lib.mapAttrsToList (
    peerHost: addr:
    "iroh://${fleet.irohEndpointIds.${peerHost}}@${addr}:${toString onixMeshIrohPort}"
  ) fleet.lanAddresses;
  onixMeshPeersCsv = lib.concatStringsSep "," onixMeshPeerIrohUrls;
  legacyTailscaleServeEnabled = config.onix.rex.legacyTailscaleServe.enable;
  legacySshBridgeEnabled = config.onix.rex.legacySshBridge.enable;
  legacyPortMeshBaseUrl = config.onix.rex.legacyPortMeshBaseUrl;

  rexOpenMesh = pkgs.writeTextFile {
    name = "rex-open-mesh";
    destination = "/bin/rex-open-mesh";
    executable = true;
    text = ''
      #!${nuBin}
      def rewrite-url [url: string, base_url: string, short_host: string] {
        let m = ($url | parse --regex '(?i)^https?://(?:localhost|127\.0\.0\.1|\[::1\]):([0-9]+)([/?#].*)?$')
        if ($m | is-empty) {
          return $url
        }
        let port_str = ($m | get 0.capture0)
        let rest = ($m | get 0.capture1? | default "")
        if ($port_str | str starts-with "0") {
          return $url
        }
        let port = ($port_str | into int)
        if $port < 1 or $port > 65535 {
          return $url
        }
        let suffix = if ($rest | is-empty) {
          "/"
        } else if ($rest | str starts-with "/") {
          $rest
        } else {
          $"/($rest)"
        }
        $"($base_url)/p/($short_host)/($port)($suffix)"
      }

      def main [...args: string] {
        if ($args | is-empty) {
          print -e "Usage: rex-open-mesh <url-or-path> [...]"
          exit 1
        }
        let in_rex = (($env.REX_SESSION? | default "" | is-not-empty) or ($env.REX_BLOCK? | default "" | is-not-empty))
        let env_port_mesh = ($env.REX_NIRI_PORT_MESH_BASE_URL? | default "" | str trim)
        let env_continuity = ($env.ONIX_MESH_CONTINUITY_URL? | default "" | str trim)
        let raw_base = if ($env_port_mesh | is-not-empty) {
          $env_port_mesh
        } else if ($env_continuity | is-not-empty) {
          $env_continuity
        } else {
          "${localContinuityUrl}"
        }
        let base_url = ($raw_base | str trim --right --char "/")
        let raw_host = (
          $env.REX_OPEN_MESH_HOST?
          | default (^/usr/bin/uname -n | str trim | str lowercase)
          | split row "."
          | first
        )
        let short_host = match $raw_host {
          "brittonrs-macbook-air" => "britton-air"
          "" => "local"
          _ => $raw_host
        }
        if $in_rex {
          let rewritten = ($args | each {|a| rewrite-url $a $base_url $short_host })
          ^${rexBin} open ...$rewritten
        } else {
          ^/usr/bin/open ...$args
        }
      }
    '';
  };

  # Keep the signed GUI intact. The Nix CLI and the existing user LaunchAgent
  # own the server; the app connects to the same personal socket.
  rexApp = pkgs.stdenvNoCC.mkDerivation {
    pname = "rex-app";
    version = "1.0.1-2429";
    src = pkgs.fetchurl {
      url = "https://blob.superlogical.com/public/rex-app/stable-arm64/Rex-1.0.1-2429.dmg";
      hash = "sha256-zCOLq3KDt1aTfTryuWD2H9iUtKw2wg2bWF46DMDAfwU=";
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
  # Prefer Aspen-native direct-LAN Iroh QUIC endpoints across all 5 fleet hosts;
  # legacy Tailscale Serve and SSH session bridges remain strictly opt-in.
  machines = inputs.self.lib.machines;
  sshHostKeys = import ../../lib/ssh-host-keys.nix { inherit lib; };
  sparks = lib.filterAttrs (name: _: machines.hasTag name "kindling-spark") machines.definitions;
  directPeers = lib.filterAttrs (
    name: m:
    lib.hasSuffix "-linux" m.system
    && machines.hasTag name "tailnet-brittonr"
    && !(primaryPeers ? ${name})
    && !(sessionPeers ? ${name})
  ) machines.definitions;
  sshPeers = directPeers // sparks;

  # Legacy opt-in SSH session bridge for hosts without direct HTTPS/onix-mesh.
  sessionPeers = lib.optionalAttrs legacySshBridgeEnabled (
    (lib.mapAttrs (_: _: {
      user = username;
      command = ''exec nc -N -U "$XDG_RUNTIME_DIR/rex/server.sock"'';
    }) sparks)
    // {
      britton-mac-pro = {
        user = "root";
        command = "exec runuser -u rex -- nc -N -U /run/rex/server.sock";
      };
    }
  );

  socketDir = "${home}/Library/Caches/rex-niri/rex-fleet";
  socketPath = name: "${socketDir}/${name}.sock";
  sessionAgent =
    name: peer:
    let
      transport = pkgs.writeTextFile {
        name = "rex-connect-${name}";
        destination = "/bin/rex-connect-${name}";
        executable = true;
        text = ''
          #!${nuBin}
          ^/usr/bin/ssh -T -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=5 -o ClearAllForwardings=yes "${peer.user}@${name}" ${builtins.toJSON peer.command}
        '';
      };
      listen = pkgs.writeTextFile {
        name = "rex-listen-${name}";
        destination = "/bin/rex-listen-${name}";
        executable = true;
        text = ''
          #!${nuBin}
          mkdir ${builtins.toJSON socketDir}
          ^/bin/chmod 0700 ${builtins.toJSON socketDir}
          ^${lib.getExe pkgs.socat} "UNIX-LISTEN:${socketPath name},mode=0600,unlink-early,fork" "EXEC:${transport}/bin/rex-connect-${name}"
        '';
      };
    in
    lib.nameValuePair "rex-connect-${name}" {
      serviceConfig = {
        Label = "org.nixos.rex-connect-${name}";
        ProgramArguments = waitAndExec (lib.escapeShellArg "${listen}/bin/rex-listen-${name}");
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

  # Direct-LAN SSH endpoints when Tailscale Serve is disabled
  # (upstream `rex` 1.0.1 does not support `iroh://` server endpoints).
  aspenNativePeers = {
    britton-desktop = "ssh://${username}@192.168.1.252";
    aspen1 = "ssh://${username}@192.168.1.239";
    aspen2 = "ssh://${username}@192.168.1.130";
    aspen3 = "ssh://${username}@192.168.1.132";
    britton-mac-pro = "ssh://${username}@192.168.1.52";
  };
  legacyTailscalePeers = {
    britton-desktop = "https://britton-desktop.bison-tailor.ts.net:${toString tailscaleServePort}";
    aspen1 = "https://aspen1.bison-tailor.ts.net:${toString tailscaleServePort}";
    aspen2 = "https://aspen2-1.bison-tailor.ts.net:${toString tailscaleServePort}";
    aspen3 = "https://aspen3-1.bison-tailor.ts.net:${toString tailscaleServePort}";
    britton-mac-pro = "https://britton-mac-pro.bison-tailor.ts.net:${toString tailscaleServePort}";
    instantfill-vm = "https://instantfill-vm.bison-tailor.ts.net";
  };
  primaryPeers =
    if legacyTailscaleServeEnabled then legacyTailscalePeers else aspenNativePeers;
  fleetEndpoints =
    primaryPeers
    // lib.optionalAttrs legacyTailscaleServeEnabled (
      lib.mapAttrs (name: _: "ssh://${username}@${name}") directPeers
      // lib.mapAttrs (
        name: _:
        if legacySshBridgeEnabled && (sessionPeers ? ${name}) then
          "unix://${socketPath name}"
        else
          "ssh://${username}@${name}"
      ) sparks
      // {
        cproof-brittonr = "ssh://brittonr@cproof-brittonr/Users/brittonr/Library/Application%20Support/rex/server.sock";
      }
    )
    // lib.optionalAttrs legacySshBridgeEnabled (
      lib.mapAttrs (name: _: "unix://${socketPath name}") sessionPeers
    );
  fleetEndpointsJson = builtins.toJSON fleetEndpoints;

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

  rexTailscaleServe = pkgs.writeTextFile {
    name = "rex-tailscale-serve-macos";
    destination = "/bin/rex-tailscale-serve-macos";
    executable = true;
    text = ''
      #!${nuBin}
      let tailscale_bin = ${builtins.toJSON tailscaleAppBin}
      if not ($tailscale_bin | path exists) {
        print -e $"rex-tailscale-serve: ($tailscale_bin) is not installed"
        exit 1
      }
      # Tailscale.app shares one binary for GUI and CLI and checks TERM/SHLVL
      # to select CLI mode; without them under launchd it fails with CLIError 3.
      with-env { TERM: ($env.TERM? | default "dumb"), SHLVL: ($env.SHLVL? | default "1") } {
        for _ in 1..30 {
          let st = (do { ^$tailscale_bin status --peers=false --json } | complete)
          if $st.exit_code == 0 {
            let parsed = (try { $st.stdout | from json --strict } catch { {} })
            if (($parsed.BackendState? | default "") == "Running") {
              ^$tailscale_bin serve --bg --https=${toString tailscaleServePort} "http://127.0.0.1:${toString tailscaleServeLocalPort}"
              exit 0
            }
          }
          sleep 1sec
        }
      }
      print -e "rex-tailscale-serve: Tailscale.app is not running after 30s"
      exit 1
    '';
  };

  rexHostsSeed = pkgs.writeTextFile {
    name = "rex-hosts-seed-macos";
    destination = "/bin/rex-hosts-seed-macos";
    executable = true;
    text = ''
      #!${nuBin}
      mut hosts_json = ""
      for _ in 1..30 {
        let res = (do { ^${rexBin} --autostart=false --timeout 3s hosts list --json } | complete)
        if $res.exit_code == 0 and ($res.stdout | str trim | is-not-empty) {
          $hosts_json = $res.stdout
          break
        }
        sleep 1sec
      }

      if ($hosts_json | is-empty) {
        print -e "rex-hosts-seed: rex hosts list did not succeed within 30s"
        exit 1
      }

      let parsed = (try { $hosts_json | from json --strict } catch { { hosts: [] } })
      let current_hosts = (
        ($parsed.hosts? | default [])
        | each {|entry| if ($entry.host? != null) { $entry.host } else { $entry } }
      )
      let desired = (${builtins.toJSON fleetEndpointsJson} | from json --strict)

      let drop_legacy_unix = ${if legacySshBridgeEnabled then "false" else "true"}
      let socket_prefix = ${builtins.toJSON "unix://${socketDir}/"}
      for row in ($desired | transpose label endpoint) {
        let target_label = ($row.label | str lowercase)
        let matching = ($current_hosts | where {|h| (($h.label? | default "" | str lowercase) == $target_label) })
        if ($matching | is-not-empty) {
          let existing_eps = ($matching | each {|h| ($h.endpoints? | default []) } | flatten)
          let has_stale = ($existing_eps | any {|ep|
            ($ep | str starts-with "iroh://") or ($drop_legacy_unix and ($ep | str starts-with $socket_prefix))
          })
          if (not ($row.endpoint in $existing_eps)) or $has_stale {
            mut args = [--endpoint $row.endpoint]
            for ep in $existing_eps {
              if ($ep | is-not-empty) and ($ep != $row.endpoint) and (not ($ep | str starts-with "iroh://")) and (not ($drop_legacy_unix and ($ep | str starts-with $socket_prefix))) {
                $args = ($args | append [--endpoint $ep])
              }
            }
            ^${rexBin} --autostart=false --timeout 5s hosts edit $row.label ...$args
          }
        } else {
          ^${rexBin} --autostart=false --timeout 5s hosts add $row.label $row.endpoint
        }
      }

      # Seed Rex.app's saved remote host directory (`RexSync.servers` in
      # `com.superlogical.rex`) with matching canonical UUIDs from `rex hosts`
      # so Rex.app connects to the fleet without duplicating local host entries.
      let rc = (do { ^/usr/bin/defaults read com.superlogical.rex rex.client.remoteControl } | complete)
      if $rc.exit_code != 0 {
        ^/usr/bin/defaults write com.superlogical.rex rex.client.remoteControl -bool true
      }

      let refreshed = (do { ^${rexBin} --autostart=false --timeout 5s hosts list --json } | complete)
      if $refreshed.exit_code == 0 and ($refreshed.stdout | str trim | is-not-empty) {
        let refreshed_parsed = (try { $refreshed.stdout | from json --strict } catch { { hosts: [] } })
        let refreshed_hosts = (
          ($refreshed_parsed.hosts? | default [])
          | each {|entry| if ($entry.host? != null) { $entry.host } else { $entry } }
        )

        let defaults_xml = (do { ^/usr/bin/defaults export com.superlogical.rex - } | complete)
        let existing_doc = (
          if $defaults_xml.exit_code == 0 {
            let ext = (do { $defaults_xml.stdout | ^/usr/bin/plutil -extract "RexSync\\.servers" raw -o - - } | complete)
            if $ext.exit_code == 0 and ($ext.stdout | str trim | is-not-empty) {
              try {
                $ext.stdout | str trim | decode base64 | decode utf-8 | from json --strict
              } catch {
                { formatVersion: 1, records: [] }
              }
            } else {
              { formatVersion: 1, records: [] }
            }
          } else {
            { formatVersion: 1, records: [] }
          }
        )

        if (($existing_doc.formatVersion? | default 1) == 1) {
          let before_records = ($existing_doc.records? | default [])
          mut next_records = $before_records

          for row in ($desired | transpose label endpoint) {
            let target_label = ($row.label | str lowercase)
            let app_endpoint = (
              if ($row.endpoint | str starts-with "ssh://") {
                $row.endpoint | str replace --regex '^((?:ssh://)[^/]+)/.*$' '$1'
              } else {
                $row.endpoint
              }
            )
            let host_entry = ($refreshed_hosts | where {|h| (($h.label? | default "" | str lowercase) == $target_label) } | get 0?)
            if $host_entry == null {
              continue
            }
            let raw_id = ($host_entry.id? | default "")
            let uuid = ($raw_id | str replace --regex '^host:' "" | str upcase)
            if ($uuid | is-empty) {
              continue
            }

            let icon = match $target_label {
              "britton-desktop" => "desktopcomputer"
              "britton-mac-pro" => "macstudio"
              "britton-fw" | "cproof-brittonr" => "macbook"
              "instantfill-vm" => "cloud"
              _ => "server.rack"
            }

            let existing_idx = (
              $next_records
              | enumerate
              | where {|it|
                  (($it.item.name? | default "" | str lowercase) == $target_label) or (($it.item.id? | default "" | str upcase) == $uuid)
                }
              | get index
              | get 0?
            )

            if $existing_idx != null {
              let rec = ($next_records | get $existing_idx)
              let cur_locs = ($rec.locators? | default [])
              let clean_locs = (
                $cur_locs
                | where {|ep|
                    ($ep | is-not-empty)
                    and (not ($ep | str starts-with "iroh://"))
                    and (not ($drop_legacy_unix and ($ep | str starts-with $socket_prefix)))
                  }
              )
              let new_locs = (
                if ($app_endpoint in $clean_locs) {
                  $clean_locs
                } else {
                  ([$app_endpoint] | append $clean_locs)
                }
              )
              mut updated = ($rec | upsert name $row.label | upsert locators $new_locs)
              let pref = ($updated.preferredURL? | default "")
              if ($pref | is-not-empty) and (($pref | str starts-with "iroh://") or ($drop_legacy_unix and ($pref | str starts-with $socket_prefix))) {
                $updated = ($updated | reject preferredURL)
              }
              $next_records = ($next_records | update $existing_idx $updated)
            } else {
              $next_records = ($next_records | append {
                id: $uuid
                name: $row.label
                icon: $icon
                locators: [$app_endpoint]
              })
            }
          }

          let next_doc = { formatVersion: 1, records: $next_records }
          if (($next_doc | to json --raw) != ($existing_doc | to json --raw)) {
            let hex = ($next_doc | to json --raw | encode utf-8 | encode hex)
            ^/usr/bin/defaults write com.superlogical.rex RexSync.servers -data $hex
          }
        }
      }
    '';
  };
in
{
  options.onix.rex = {
    legacyTailscaleServe.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Expose macOS Rex over host Tailscale Serve (`org.nixos.rex-tailscale-serve`),
        loopback HTTP extra-listener (`127.0.0.1:17443`), and `*.bison-tailor.ts.net:7443`
        plus Tailnet/ProxyJump `ssh://` fleet host seeds. Defaults to `true` so roaming
        macOS laptops stay connected to the entire fleet off-LAN.
      '';
    };

    legacySshBridge.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Opt-in legacy SSH Unix-socket bridge LaunchAgents for macOS. Defaults
        to `false` under `onix-mesh` Aspen Dataspace continuity.
      '';
    };

    legacyPortMeshBaseUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Optional legacy Tailscale Serve Port Mesh base URL override. Defaults to
        `null` so macOS clients use peer-discovered `ONIX_MESH_PEERS` instead of
        a hardcoded `britton-desktop:7444` SPOF.
      '';
    };
  };

  config = {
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
    # sessions can reach macOS GUI/Keychain/OmniWM user services.
    launchd.user.agents =
      lib.mapAttrs' sessionAgent sessionPeers
      // lib.optionalAttrs legacyTailscaleServeEnabled {
        rex-tailscale-serve.serviceConfig = {
          Label = "org.nixos.rex-tailscale-serve";
          ProgramArguments = waitAndExec (lib.escapeShellArg "${rexTailscaleServe}/bin/rex-tailscale-serve-macos");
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
      }
      // {
        rex.serviceConfig = {
          Label = "org.nixos.rex";
          ProgramArguments = waitAndExec (
            lib.concatStringsSep " " (
              [
                (lib.escapeShellArg (lib.getExe rex))
                "server"
                "run"
                "--config"
                (lib.escapeShellArg "${./init.lua}")
              ]
              ++ lib.optionals legacyTailscaleServeEnabled [
                "--extra-listen"
                (lib.escapeShellArg "http://127.0.0.1:${toString tailscaleServeLocalPort}")
                "--allow-anonymous"
              ]
            )
          );
          EnvironmentVariables =
            {
              HOME = home;
              PATH = rexPath;
              REX_TERM = "xterm-256color";
              ONIX_MESH_CONTINUITY_MODE = "dataspace";
              ONIX_MESH_DATASPACE_PORT = "onix.mesh.continuity.dataspace.v1";
              ONIX_MESH_CONTINUITY_URL = localContinuityUrl;
              ONIX_MESH_PEERS = onixMeshPeersCsv;
              REX_NIRI_LEGACY_SSH_TUNNELS = if legacySshBridgeEnabled then "1" else "0";
              BROWSER = "rex-open-mesh";
            }
            // lib.optionalAttrs (legacyPortMeshBaseUrl != null) {
              REX_NIRI_PORT_MESH_BASE_URL = legacyPortMeshBaseUrl;
            };
          WorkingDirectory = home;
          RunAtLoad = true;
          KeepAlive = true;
          ThrottleInterval = 5;
          StandardOutPath = "${home}/Library/Logs/rex.log";
          StandardErrorPath = "${home}/Library/Logs/rex.err.log";
        };

        rex-hosts-seed.serviceConfig = {
          Label = "org.nixos.rex-hosts-seed";
          ProgramArguments = waitAndExec (lib.escapeShellArg "${rexHostsSeed}/bin/rex-hosts-seed-macos");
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
  };
}
