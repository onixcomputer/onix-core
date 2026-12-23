{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # Herdr's desktop app and the herdr-core it drives come from the pinned
  # llm-agents package set, as on aspen3. The wrapped `herdr` below stays the
  # fleet terminal multiplexer and plugin source.
  herdrAppPackage = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.herdr-app;
  ompPackage = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.omp;

  # Tailnet addresses of the hosts the laptop reaches. Tailscale routes them
  # on home Wi-Fi, a hotspot or travel alike, so nothing below depends on the
  # LAN or on mDNS.
  tailnet = {
    britton-desktop = "100.110.43.11";
    aspen3 = "100.108.13.4";
    aspen1 = "100.100.103.95";
    aspen2 = "100.82.25.30";
    cproof-brittonr = "100.79.193.18";
    britton-mac-pro = "100.106.23.67";
  };

  # The laptop's existing known_hosts entry for the desktop is keyed by its
  # mDNS name; keep that as the host-key alias whatever address is dialed.
  desktopHostKeyAlias = "britton-desktop.local";

  sshHostKeys = import ../../lib/ssh-host-keys.nix { inherit lib; };

  # r[impl onix.britton-air.underclass-tailnet]
  # The laptop shares britton-desktop's Underclass pool over the same SSH
  # tunnel as aspen3. The pool's proxy key stays on the desktop and is read
  # over SSH by the OMP provider when it starts.
  # macOS's local-network policy blocks the Nix store OpenSSH from a
  # LaunchAgent, so use the system SSH. Both dial the desktop's tailnet
  # address and bypass connection multiplexing, so a stale ControlMaster can
  # never hang the key read or fork the tunnel away from launchd.
  # The remote `cat` resolves through the desktop's PATH.
  desktopSshOptions = [
    "BatchMode=yes"
    "StrictHostKeyChecking=yes"
    "ConnectTimeout=10"
    "ControlMaster=no"
    "ControlPath=none"
    "HostName=${tailnet.britton-desktop}"
    "HostKeyAlias=${desktopHostKeyAlias}"
  ];
  underclassProviderConfig = pkgs.writeText "omp-underclass-provider.json" (
    builtins.toJSON {
      baseUrl = "http://127.0.0.1:8080/v1";
      apiKey = "!/usr/bin/ssh ${
        lib.concatMapStringsSep " " (option: "-o ${option}") desktopSshOptions
      } britton-desktop cat /run/secrets/vars/per-machine/britton-desktop/underclass/proxy-key";
    }
  );
  underclassExtension = pkgs.runCommand "omp-underclass-provider" { } ''
    mkdir -p $out
    cp ${../../modules/llm-agents/underclass.ts} $out/index.ts
    cp ${underclassProviderConfig} $out/provider.json
  '';

  # r[impl onix.britton-air.tailnet-ssh]
  # Interactive SSH to the fleet over the tailnet, multiplexed so repeated
  # sessions (git, rsync, herdr) reuse one authenticated connection.
  tailnetSshHost =
    {
      address,
      user,
      hostKeyAlias ? null,
    }:
    {
      HostName = address;
      User = user;
      IdentityFile = "~/.ssh/framework";
      IdentitiesOnly = true;
      ServerAliveInterval = 30;
      ServerAliveCountMax = 3;
      ControlMaster = "auto";
      ControlPath = "~/.ssh/cm-%r@%h:%p";
      ControlPersist = "10m";
    }
    // lib.optionalAttrs (hostKeyAlias != null) { HostKeyAlias = hostKeyAlias; };
in
{
  imports = [
    # Shared cross-platform modules
    ../../inventory/tags/common/shared-nix.nix
    ../../inventory/tags/common/shared-users.nix
    ../../inventory/tags/common/shared-dev.nix
    ../../inventory/tags/common/herdr-iroh.nix
    ../../modules/swarm-news/client.nix
    ../../modules/rex/darwin.nix
    ../../modules/tern/darwin.nix

    # nix-index + comma
    inputs.nix-index-database.darwinModules.nix-index

    # Package pinning through nixpkgs-multiverse (see AGENTS.md)
    inputs.multiverse.darwinModules.default

    # AeroSpace bindings projected from the shared keymap.ncl.
    ./keymap-macos.nix

    # Twin menu bar HUD (sketchybar + choose) and battery-aware offload.
    ./hud-macos.nix
    ./liquid-compute.nix
  ];

  # A swarm member without clan vars: iroh-news makes its own key, approved
  # once from britton-desktop (docs/swarm-news.md).
  onix.swarmNews = {
    enable = true;
    username = "britton-air";
  };

  # Roaming macOS laptop: keep Tailscale Serve (:7443), Tailnet fleet seeds
  # (all Linux/macOS hosts + sparks via ProxyJump), and Port Mesh (:7444) active.
  onix.rex = {
    legacyTailscaleServe.enable = true;
    legacyPortMeshBaseUrl = "https://britton-desktop.bison-tailor.ts.net:7444";
  };

  # Fast macOS Rust dev/test builds: unpacked split-debuginfo skips slow
  # dsymutil bundling on every link, and line-tables-only shrinks artifacts.
  environment.variables = {
    CARGO_BUILD_PIPELINING = "true";
    CARGO_NET_GIT_FETCH_WITH_CLI = "true";
    CARGO_PROFILE_DEV_DEBUG = "line-tables-only";
    CARGO_PROFILE_DEV_SPLIT_DEBUGINFO = "unpacked";
    CARGO_PROFILE_TEST_DEBUG = "line-tables-only";
    CARGO_PROFILE_TEST_SPLIT_DEBUGINFO = "unpacked";
    CARGO_REGISTRIES_CRATES_IO_PROTOCOL = "sparse";
  };

  # Per-package pins maintained by `mvs lock`; installs nothing until
  # `multiverse.enable = true` is set (see AGENTS.md "Package pinning").
  multiverse.lock = ../../multiverse.lock;

  nixpkgs.hostPlatform = "aarch64-darwin";
  nixpkgs.config.allowUnfree = true;

  # The account predates the shared Darwin uid (555); nix-darwin cannot
  # change an existing uid, and Home Manager refuses to activate when its
  # home.uid differs from the account. Declare the actual uid for this host.
  users.users.brittonr.uid = lib.mkForce 501;

  system = {
    stateVersion = 6;
    primaryUser = "brittonr";

    # macOS system preferences
    defaults = {
      NSGlobalDomain = {
        AppleShowAllExtensions = true;
        AppleShowAllFiles = true;
        InitialKeyRepeat = 15;
        KeyRepeat = 2;
      };
      dock = {
        autohide = true;
        show-recents = false;
        tilesize = 48;
      };
      finder = {
        AppleShowAllExtensions = true;
        FXPreferredViewStyle = "Nlsv"; # List view
        ShowPathbar = true;
        ShowStatusBar = true;
      };
      trackpad = {
        Clicking = true; # Tap to click
        TrackpadThreeFingerDrag = true;
      };
    };

    # Keyboard remapping — Caps Lock to Escape
    keyboard = {
      enableKeyMapping = true;
      remapCapsLockToEscape = true;
    };
  };

  # r[impl onix.britton-air.laptop-power]
  # A normal laptop: it is no longer a remote builder (britton-mac-pro builds
  # aarch64-linux natively), so it may sleep on AC, on battery and with the
  # lid shut. pmset settings persist across generations, so re-enable lid
  # sleep explicitly where the old builder role had set `disablesleep 1`.
  # Sleep is managed only through pmset here; nix-darwin's power.sleep uses
  # systemsetup, which does not distinguish AC from battery.
  system.activationScripts.postActivation.text = ''
    pmset -a disablesleep 0
    pmset -c sleep 30 displaysleep 10
    pmset -b sleep 15 displaysleep 5

    # Reclaim the retired linux-builder VM's disk image once its launchd
    # daemon is gone. The VM was ephemeral, so nothing here is kept state.
    if [ ! -e /Library/LaunchDaemons/org.nixos.linux-builder.plist ] \
      && [ -d /var/lib/linux-builder ]; then
      rm -rf /var/lib/linux-builder
    fi
  '';

  # SSH — allow root login with key only (for clan deploys)
  services.openssh.extraConfig = ''
    PermitRootLogin prohibit-password
  '';

  # r[impl onix.britton-air.tailnet-ssh]
  # Pin the fleet's host keys (from Clan vars) under every name and tailnet
  # address the laptop dials, so StrictHostKeyChecking=yes holds off-LAN.
  programs.ssh.knownHosts = {
    britton-desktop = {
      hostNames = [
        "britton-desktop"
        desktopHostKeyAlias
        tailnet.britton-desktop
      ];
      publicKey = sshHostKeys.requirePublicKey "britton-desktop";
    };
    aspen3 = {
      hostNames = [
        "aspen3"
        "aspen3.clan"
        tailnet.aspen3
      ];
      publicKey = sshHostKeys.requirePublicKey "aspen3";
    };
    # aspen1's live key is the one in the signed Clan certificate, not
    # the older raw key in openssh/ssh.id_ed25519.pub.
    aspen1 = {
      hostNames = [ "aspen1.clan" ];
      certAuthority = true;
      publicKeyFile = ../../vars/shared/openssh-ca/id_ed25519.pub/value;
    };
    aspen2 = {
      hostNames = [
        "aspen2"
        tailnet.aspen2
      ];
      publicKey = sshHostKeys.requirePublicKey "aspen2";
    };
    britton-mac-pro = {
      hostNames = [
        "britton-mac-pro"
        tailnet.britton-mac-pro
      ];
      publicKey = sshHostKeys.requirePublicKey "britton-mac-pro";
    };
  };

  # Enable touch ID for sudo
  security.pam.services.sudo_local.touchIdAuth = true;

  # Distrust the roots behind the eight compromised eMudhra intermediates
  # (CVE-2026-111943). This is the nix-darwin#1876 + #1882 list; the locked
  # nix-darwin (f0ec2b3) predates both, so drop this once the lock carries them.
  # NSS 3.131.1 removes the emSign roots itself, and buildcatrust fails on
  # blacklisted names that are absent, hence the version guard.
  security.pki.caCertificateBlacklist = [
    "Comodo AAA Services root"
  ]
  ++ lib.optionals (lib.versionOlder pkgs.cacert.version "3.131.1") [
    "emSign ECC Root CA - G3"
    "emSign Root CA - C1"
    "emSign ECC Root CA - C3"
  ];

  # nix-index + comma
  programs.nix-index-database.comma.enable = true;
  programs.direnv.enable = true;

  # The wrapped Herdr core (fleet plugin bundle + Nickel-rendered config from
  # the herdr Home Manager profile) and the desktop app. aspen3 installs the
  # core system-wide and the app in the user profile; britton-air matches it.
  environment.systemPackages = [ pkgs.herdr ];

  home-manager.users.brittonr = {
    imports = [ ./darwin-relay.nix ];

    home.packages = [
      herdrAppPackage
      ompPackage
    ];

    home.file.".omp/agent/extensions/underclass".source = underclassExtension;

    # r[impl onix.britton-air.underclass-tailnet]
    # Mesh-LLM's Underclass pool is loopback-only on britton-desktop. Keep the
    # same local 8080 endpoint as aspen3 by forwarding it over SSH. Off the
    # tailnet the connection fails within ConnectTimeout and launchd retries
    # every ThrottleInterval seconds instead of spinning.
    launchd.agents.underclass-ssh-tunnel = {
      enable = true;
      config = {
        ProgramArguments = [
          "/usr/bin/ssh"
          "-4"
          "-T"
          "-N"
        ]
        ++ lib.concatMap (option: [
          "-o"
          option
        ]) desktopSshOptions
        ++ [
          "-o"
          "ExitOnForwardFailure=yes"
          "-o"
          "ServerAliveInterval=30"
          "-o"
          "ServerAliveCountMax=3"
          "-L"
          "127.0.0.1:8080:127.0.0.1:8080"
          "britton-desktop"
        ];
        RunAtLoad = true;
        KeepAlive = true;
        ThrottleInterval = 30;
        WorkingDirectory = "/Users/brittonr";
        EnvironmentVariables = {
          HOME = "/Users/brittonr";
          PATH = "/run/current-system/sw/bin:/usr/bin:/bin:/usr/sbin:/sbin";
        };
        StandardOutPath = "/Users/brittonr/Library/Logs/underclass-ssh-tunnel.log";
        StandardErrorPath = "/Users/brittonr/Library/Logs/underclass-ssh-tunnel.err.log";
      };
    };

    # Reuse the verified .local host key for cproof even off the LAN.
    programs.ssh = {
      enable = true;
      settings = {
        britton-desktop = tailnetSshHost {
          address = tailnet.britton-desktop;
          user = "brittonr";
          hostKeyAlias = desktopHostKeyAlias;
        };
        aspen3 = tailnetSshHost {
          address = tailnet.aspen3;
          user = "brittonr";
        };
        aspen1 = tailnetSshHost {
          address = tailnet.aspen1;
          user = "brittonr";
          hostKeyAlias = "aspen1.clan";
        };
        aspen2 = tailnetSshHost {
          address = tailnet.aspen2;
          user = "brittonr";
        };
        # Unprivileged account for interactive sessions and liquid-compute
        # offloads/builds (never run offload or mirror sync as root).
        britton-mac-pro = tailnetSshHost {
          address = tailnet.britton-mac-pro;
          user = "brittonr";
        };
        cproof-brittonr = tailnetSshHost {
          address = tailnet.cproof-brittonr;
          user = "brittonr";
          hostKeyAlias = "cproof-brittonr.local";
        };
        instantfill-vm = {
          HostName = "instantfill-vm.tailc6809.ts.net";
          User = "britton";
          IdentityFile = "~/.ssh/framework";
          IdentitiesOnly = true;
        };
      };
    };
  };

  # brittonr stays trusted for user-level builds and `nix copy` into the
  # laptop's store; deploy-britton-air.sh itself copies as root.
  nix.settings.trusted-users = [
    "root"
    "brittonr"
    "@admin"
    "@wheel"
  ];
}
