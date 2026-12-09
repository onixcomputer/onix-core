{
  config,
  lib,
  pkgs,
  inputs,
  self,
  ...
}:
{
  imports = [
    inputs.srvos.nixosModules.common
    inputs.srvos.nixosModules.mixins-nix-experimental
    inputs.srvos.nixosModules.mixins-trusted-nix-caches
    inputs.nix-index-database.nixosModules.nix-index
    inputs.multiverse.nixosModules.default
    inputs.underclass.nixosModules.default
    inputs.herdr-iroh.nixosModules.herdr-iroh
    inputs.kiln-fleet.nixosModules.disk-gc
    ../../modules/rex/nixos.nix
    ./common/fhs-compat.nix
    ./common/zswap.nix
    ./common/nix-signing.nix
    ./common/berkeley-mono-font.nix
    ./common/shared-nix.nix
    ./common/shared-users.nix
    ./common/wasm-lib.nix
  ];

  # Per-package pins maintained by `mvs lock` (see AGENTS.md "Package
  # pinning"). Entries install only when `multiverse.enable = true` is set
  # per machine; until then they resolve as `config.multiverse.locked.<attr>`.
  multiverse.lock = ../../multiverse.lock;

  nixpkgs.config.allowUnfree = true;

  # Stamp every built system with its git revision.
  # Makes `nixos-version --json` show exactly what's deployed.
  system.configurationRevision = self.rev or self.dirtyRev or null;

  clan.core.settings.state-version.enable = true;
  clan.core.sops.defaultGroups = [ "admins" ];

  # nix-index-database: pre-built index for nix-locate (no local indexing).
  # comma: run uninstalled packages with `, htop`.
  # Replaces the broken default command-not-found handler.
  programs.nix-index-database.comma.enable = true;
  programs.command-not-found.enable = false;

  services = {
    # Enable Avahi for mDNS service discovery and .local hostname resolution
    avahi = {
      enable = true;
      nssmdns4 = true;
    };

    # Enable SSH agent forwarding on the server side
    openssh.settings.AllowAgentForwarding = true;

    # IRQ balancing for better multi-core performance
    # Prevents UI freezes during heavy load (compilation, etc.)
    irqbalance.enable = true;
  };

  # RAM-based /tmp (faster, reduces SSD wear, auto-cleanup on reboot)
  boot.tmp.useTmpfs = lib.mkDefault true;

  boot.kernel.sysctl = {
    # BBR congestion control — better throughput on lossy/high-latency links
    # (Tailscale tunnels, remote deploys). fq qdisc required for BBR pacing.
    "net.core.default_qdisc" = "fq";
    "net.ipv4.tcp_congestion_control" = "bbr";

    # TCP Fast Open — saves a round-trip on repeated connections (client+server)
    "net.ipv4.tcp_fastopen" = 3;

    # inotify limits — default 8192 is too low for IDEs, nix builds, file watchers
    "fs.inotify.max_user_watches" = 1048576;
    "fs.inotify.max_user_instances" = 1024;
  };

  systemd = {
    # Faster shutdown — default 90s timeout is painful when a service hangs.
    # Hung services get SIGKILL after 5s instead of blocking reboot for
    # a minute and a half.
    settings.Manager.DefaultTimeoutStopSec = "5s";

    # Stopgap for the eMudhra intermediate compromise (CVE-2026-111943).
    # nixpkgs' certifi copies the unpatched pkgs.cacert bundle, so Python
    # services that verify through requests/httpx ignore the NixOS distrust
    # list. Point certifi at the system bundle until nixpkgs ships cacert
    # 3.131.1, which drops the roots itself; delete this block after that.
    globalEnvironment = lib.mkIf (lib.versionOlder pkgs.cacert.version "3.131.1") {
      NIX_SSL_CERT_FILE = config.security.pki.caBundle;
    };

    services = {
      # Redirect Nix builds to /var/tmp (not RAM) to avoid OOM on large builds
      nix-daemon.environment.TMPDIR = "/var/tmp";

      # Nix GC root cleanup — stale gcroots prevent nix-collect-garbage from
      # reclaiming store paths even after the referencing profile is gone.
      nix-cleanup-gcroots.serviceConfig = {
        Type = "oneshot";
        User = "root";
        ExecStart = lib.getExe (
          pkgs.writeShellApplication {
            name = "nix-cleanup-gcroots";
            runtimeInputs = [
              pkgs.coreutils
              pkgs.findutils
              pkgs.gnugrep
            ];
            text = ''
              # Entries vanish under concurrent builds and GC, and a dangling
              # root can point into a home or FUSE mount root cannot stat.
              # Those are benign here; any other find error fails the unit.
              benign=': (No such file or directory|Permission denied)$'
              errors="$(mktemp)"
              trap 'rm -f "$errors"' EXIT
              status=0

              prune() {
                if find "$@" 2>"$errors"; then
                  return 0
                fi
                if [ ! -s "$errors" ] || grep -qvE "$benign" "$errors"; then
                  cat "$errors" >&2
                  status=1
                else
                  echo "nix-cleanup-gcroots: ignored vanished or unreadable entries:"
                  cat "$errors"
                fi
              }

              # Delete automatic gcroots older than 30 days.
              for dir in /nix/var/nix/gcroots/auto /nix/var/nix/gcroots/per-user; do
                if [ -d "$dir" ]; then
                  prune "$dir" -ignore_readdir_race -type l -mtime +30 -delete
                fi
              done
              # Clean stale temproots left by nix-collect-garbage.
              if [ -d /nix/var/nix/temproots ]; then
                prune /nix/var/nix/temproots -ignore_readdir_race -type f -mtime +10 -delete
              fi
              # Remove broken symlinks from gcroots.
              prune /nix/var/nix/gcroots -ignore_readdir_race -xtype l -delete

              exit "$status"
            '';
          }
        );
      };
    };

    timers.nix-cleanup-gcroots = {
      timerConfig = {
        OnCalendar = [ "weekly" ];
        Persistent = true;
      };
      wantedBy = [ "timers.target" ];
    };
  };

  # NixOS-specific packages (shared packages live in shared-dev.nix via dev tag)
  environment.systemPackages = with pkgs; [
    kitty.terminfo
    wezterm.terminfo
  ];

  # Don't restart networkd during rebuild — prevents SSH disconnects
  # when deploying remotely.
  systemd.services.systemd-networkd.stopIfChanged = false;

  # srvos common/networking.nix sets systemd-resolved.stopIfChanged = false,
  # which creates a broken unit (no ExecStart) unless resolved is enabled.
  # resolved also integrates well with Tailscale MagicDNS.
  services.resolved.enable = true;

  networking = {
    networkmanager.enable = true;
    useNetworkd = false;

    # nftables replaces iptables — build-time ruleset validation via checkRuleset
    nftables.enable = true;

    # Explicit NTP servers — systemd-timesyncd can't discover them via DHCP
    # when NetworkManager manages interfaces instead of systemd-networkd.
    # Without this, timesyncd never syncs (Server: n/a, Packet count: 0).
    timeServers = [
      "0.nixos.pool.ntp.org"
      "1.nixos.pool.ntp.org"
      "2.nixos.pool.ntp.org"
      "3.nixos.pool.ntp.org"
    ];
  };

  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_US.UTF-8";
    LC_IDENTIFICATION = "en_US.UTF-8";
    LC_MEASUREMENT = "en_US.UTF-8";
    LC_MONETARY = "en_US.UTF-8";
    LC_NAME = "en_US.UTF-8";
    LC_NUMERIC = "en_US.UTF-8";
    LC_PAPER = "en_US.UTF-8";
    LC_TELEPHONE = "en_US.UTF-8";
    LC_TIME = "en_US.UTF-8";
  };
}
