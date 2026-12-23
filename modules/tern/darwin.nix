{
  config,
  lib,
  pkgs,
  ...
}:
let
  nuBin = lib.getExe pkgs.nushell;
  username = config.system.primaryUser;
  inherit (config.users.users.${username}) home;
  stateDir = "${home}/Library/Application Support/Tern";
  listenAddr = config.onix.tern.listenAddr;

  # Keep Stencil Labs' signed Tern.app bundle intact; expose both the GUI app
  # under /Applications/Nix Apps/Tern.app and the `tern` CLI on PATH.
  ternApp = pkgs.stdenvNoCC.mkDerivation {
    pname = "tern-app";
    version = "1.0.3";
    src = pkgs.fetchurl {
      url = "https://dl.stencil.so/builds/tern/20261223-151650-8055aad/Tern-1.0.3-macos-arm64.zip";
      hash = "sha256-e+s0STUxgl/w3JrCJEa/gRKz8Q5Kyzyz/gmyM9mJvks=";
    };
    nativeBuildInputs = [ pkgs.unzip ];
    dontUnpack = true;
    dontFixup = true;
    installPhase = ''
      mkdir -p "$out/Applications" "$out/bin"
      unzip -q "$src" -d "$out/Applications"
      test -x "$out/Applications/Tern.app/Contents/MacOS/tern"
      ln -s ../Applications/Tern.app/Contents/MacOS/tern "$out/bin/tern"
    '';
  };
  ternBin = "${ternApp}/bin/tern";

  ternPath = lib.concatStringsSep ":" [
    "/etc/profiles/per-user/${username}/bin"
    "/run/current-system/sw/bin"
    "/usr/bin"
    "/bin"
    "/usr/sbin"
    "/sbin"
  ];

  # Wrap launchd entries that exec a /nix/store path with wait4path so boot-time
  # launches wait for the /nix APFS volume instead of failing with EX_CONFIG 78.
  waitAndExec = cmd: [
    "/bin/sh"
    "-c"
    "/bin/wait4path /nix/store && exec ${cmd}"
  ];

  # Verified post-quantum (Ed448+ML-DSA-44) host key fingerprints from live
  # fleet hosts (`tern remote host-key`), keyed by Tailnet address, host alias,
  # and relay endpoint ID (so both direct Tailnet UDP and relay fallback link).
  trustedPeersJson = builtins.toJSON config.onix.tern.trustedHosts;
  savedHostsJson = builtins.toJSON config.onix.tern.savedHosts;

  ternHostsSeed = pkgs.writeTextFile {
    name = "tern-hosts-seed-macos";
    destination = "/bin/tern-hosts-seed-macos";
    executable = true;
    text = ''
      #!${nuBin}
      let state_dir = ${builtins.toJSON stateDir}
      mkdir $state_dir
      ^/bin/chmod 0700 $state_dir

      # Ensure this Mac's fleet SSH public key is authorized for incoming
      # `tern remote serve --user` connections from peer fleet machines.
      let pub_path = $"($env.HOME)/.ssh/framework.pub"
      let auth_path = $"($env.HOME)/.ssh/authorized_keys"
      if ($pub_path | path exists) {
        let pub_key = (open --raw $pub_path | str trim)
        if ($pub_key | is-not-empty) {
          mkdir $"($env.HOME)/.ssh"
          ^/bin/chmod 0700 $"($env.HOME)/.ssh"
          let existing = (if ($auth_path | path exists) { open --raw $auth_path } else { "" })
          if not ($existing | str contains $pub_key) {
            let prefix = (if ($existing | is-empty) or ($existing | str ends-with "\n") { "" } else { "\n" })
            $"($prefix)($pub_key)\n" | save --append $auth_path
            ^/bin/chmod 0600 $auth_path
          }
        }
      }

      let trusted = (${builtins.toJSON trustedPeersJson} | from json --strict)
      for row in ($trusted | transpose target fingerprint) {
        let res = (do { ^${ternBin} remote trust $row.target $row.fingerprint } | complete)
        if $res.exit_code != 0 {
          print -e $"tern-hosts-seed: failed to trust ($row.target): ($res.stderr | str trim)"
        }
      }

      # Seed saved hosts in `hosts` (`<address>\t<label>`, one per line) while
      # preserving any user-added entries.
      let hosts_file = $"($state_dir)/hosts"
      let existing_hosts = (if ($hosts_file | path exists) { open --raw $hosts_file } else { "# Remote hosts Tern connects to: [user@]host[:port] or [user@]<endpoint id>, one per line,\n# optionally followed by a tab and the name Tern shows for it.\n" })
      mut next_hosts = $existing_hosts
      let saved = (${builtins.toJSON savedHostsJson} | from json --strict)
      for row in ($saved | transpose label address) {
        let line = $"($row.address)\t($row.label)"
        let has_entry = ($next_hosts | lines | any {|l| ($l | str trim | str starts-with $"($row.address)\t") or (($l | str trim) == $row.address) })
        if not $has_entry {
          let prefix = (if ($next_hosts | is-empty) or ($next_hosts | str ends-with "\n") { "" } else { "\n" })
          $next_hosts = $"($next_hosts)($prefix)($line)\n"
        }
      }
      if $next_hosts != $existing_hosts {
        $next_hosts | save --force $hosts_file
        ^/bin/chmod 0600 $hosts_file
      }
    '';
  };
in
{
  options.onix.tern = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Install Tern.app + CLI and run the per-user Tern remote service on macOS.";
    };

    listenAddr = lib.mkOption {
      type = lib.types.str;
      default = "0.0.0.0:8376";
      description = "UDP bind address for `tern remote serve --user`.";
    };

    trustedHosts = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = {
        "aspen3:8376" = "SHA256:2iMh4nny9jaqwZf5eRoEHgfs2xDWLecOxRh7YzShMQE";
        "aspen3-1:8376" = "SHA256:2iMh4nny9jaqwZf5eRoEHgfs2xDWLecOxRh7YzShMQE";
        "100.108.13.4:8376" = "SHA256:2iMh4nny9jaqwZf5eRoEHgfs2xDWLecOxRh7YzShMQE";
        "01da2321e279f2f636aac197f9791a041e07ecdb10d62de70ec5187b6334a13101" = "SHA256:2iMh4nny9jaqwZf5eRoEHgfs2xDWLecOxRh7YzShMQE";
        "aspen2:8376" = "SHA256:rOothR02PM+vdxkhqBdrAj0NR7I4kCNv6gaPBFH+nwE";
        "aspen2-1:8376" = "SHA256:rOothR02PM+vdxkhqBdrAj0NR7I4kCNv6gaPBFH+nwE";
        "100.82.25.30:8376" = "SHA256:rOothR02PM+vdxkhqBdrAj0NR7I4kCNv6gaPBFH+nwE";
        "01acea2d851d363ccfaf771921a8176b023d0d47b23890236fea068f0451fe9f01" = "SHA256:rOothR02PM+vdxkhqBdrAj0NR7I4kCNv6gaPBFH+nwE";
        "britton-desktop:8376" = "SHA256:x5az4jkjZJh20kmFVqZDrLiluYtuCsiFimxtxmv720M";
        "100.110.43.11:8376" = "SHA256:x5az4jkjZJh20kmFVqZDrLiluYtuCsiFimxtxmv720M";
        "01c796b3e23923649876d2498556a643acb8a5b98b6e0ac8858a6c6dc66bfbdb43" = "SHA256:x5az4jkjZJh20kmFVqZDrLiluYtuCsiFimxtxmv720M";
        "britton-mac-pro:8376" = "SHA256:0BYe38zHQJx9bLItXYFcU+lutPyOwaxQr5sFE2P2tqY";
        "100.106.23.67:8376" = "SHA256:0BYe38zHQJx9bLItXYFcU+lutPyOwaxQr5sFE2P2tqY";
        "01d0161edfccc7409c7d6cb22d5d815c53e96eb4fc8ec1ac50af9b051363f6b6a6" = "SHA256:0BYe38zHQJx9bLItXYFcU+lutPyOwaxQr5sFE2P2tqY";
      };
      description = "Map of HOST:PORT or endpoint ID to verified SHA256 post-quantum host key fingerprints pinned via `tern remote trust`.";
    };

    savedHosts = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = {
        aspen3 = "brittonr@100.108.13.4";
        aspen2 = "brittonr@100.82.25.30";
        britton-desktop = "brittonr@100.110.43.11";
        britton-mac-pro = "brittonr@100.106.23.67";
      };
      description = "Map of display label to `[user@]host[:port]` address seeded into Tern's saved hosts list.";
    };
  };

  config = lib.mkIf config.onix.tern.enable {
    environment.systemPackages = [ ternApp ];

    launchd.user.agents = {
      tern-remote.serviceConfig = {
        Label = "org.nixos.tern-remote";
        ProgramArguments = waitAndExec (
          lib.concatStringsSep " " [
            (lib.escapeShellArg ternBin)
            "remote"
            "serve"
            "--user"
            "--listen"
            (lib.escapeShellArg listenAddr)
            "--state-dir"
            (lib.escapeShellArg stateDir)
          ]
        );
        EnvironmentVariables = {
          HOME = home;
          PATH = ternPath;
        };
        WorkingDirectory = home;
        RunAtLoad = true;
        KeepAlive = true;
        ThrottleInterval = 5;
        StandardOutPath = "${home}/Library/Logs/tern-remote.log";
        StandardErrorPath = "${home}/Library/Logs/tern-remote.err.log";
      };

      tern-hosts-seed.serviceConfig = {
        Label = "org.nixos.tern-hosts-seed";
        ProgramArguments = waitAndExec (lib.escapeShellArg "${ternHostsSeed}/bin/tern-hosts-seed-macos");
        EnvironmentVariables = {
          HOME = home;
          PATH = ternPath;
        };
        WorkingDirectory = home;
        RunAtLoad = true;
        KeepAlive.SuccessfulExit = false;
        ThrottleInterval = 30;
        StandardOutPath = "${home}/Library/Logs/tern-hosts-seed.log";
        StandardErrorPath = "${home}/Library/Logs/tern-hosts-seed.err.log";
      };
    };
  };
}
