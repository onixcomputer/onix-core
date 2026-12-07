{ lib, pkgs, ... }:
{
  virtualisation.docker = {
    enable = true;
    enableOnBoot = true;
    liveRestore = true; # Keep containers running during daemon downtime

    daemon.settings = {
      storage-driver = "overlay2";
      data-root = "/var/lib/docker";

      log-driver = "journald";
      log-opts.tag = "{{.Name}}/{{.ID}}";

      default-address-pools = [
        {
          base = "172.30.0.0/16";
          size = 24;
        }
      ];

      dns = [
        "1.1.1.1"
        "8.8.8.8"
      ];

      userland-proxy = false;
      experimental = true;

      registry-mirrors = [ "https://mirror.gcr.io" ];
      insecure-registries = [ ];
    };

    autoPrune = {
      enable = true;
      dates = "weekly";
      flags = [
        "--all"
        "--volumes"
      ];
    };
  };

  virtualisation.containers.enable = true;

  environment.systemPackages = with pkgs; [
    docker
    docker-compose
    docker-buildx
    docker-credential-helpers
    dive # Docker image layer explorer
    lazydocker # Terminal UI for Docker
    ctop # Container metrics viewer
    podman-tui # Terminal UI for containers
  ];

  # trustedInterfaces handles docker0 traffic - nftables manages this automatically
  networking.firewall.trustedInterfaces = [ "docker0" ];

  boot.kernelModules = [
    "overlay"
    "br_netfilter"
  ];

  boot.kernel.sysctl = {
    "net.bridge.bridge-nf-call-iptables" = 1;
    "net.bridge.bridge-nf-call-ip6tables" = 1;
    "net.ipv4.ip_forward" = 1;
    "net.ipv6.conf.all.forwarding" = 1;
  };

  security = {
    apparmor.enable = true;
    allowUserNamespaces = true; # For rootless containers
  };

  systemd = {
    services = {
      docker = {
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = {
          Restart = "on-failure";
          RestartSec = "5s";
        };
        startLimitIntervalSec = 60;
        startLimitBurst = 3;
      };

      # virtualisation.docker.autoPrune's docker-prune.service runs on the
      # same weekly schedule, and the daemon refuses a second concurrent
      # prune. Order after it, serialize runs of this unit, and treat a prune
      # already in progress as done rather than as a failure.
      docker-gc = {
        description = "Docker garbage collection";
        after = [
          "docker.service"
          "docker-prune.service"
        ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe (
            pkgs.writeShellApplication {
              name = "docker-gc";
              runtimeInputs = [
                pkgs.coreutils
                pkgs.docker
                pkgs.gnugrep
                pkgs.util-linux
              ];
              text = ''
                exec 9>/run/docker-gc.lock
                if ! flock -n 9; then
                  echo "docker-gc: another docker-gc run holds /run/docker-gc.lock; skipping"
                  exit 0
                fi

                output="$(mktemp)"
                trap 'rm -f "$output"' EXIT
                if docker system prune -af --volumes >"$output" 2>&1; then
                  cat "$output"
                  exit 0
                fi
                cat "$output" >&2
                if grep -q "a prune operation is already running" "$output"; then
                  echo "docker-gc: the daemon is already pruning; skipping this run"
                  exit 0
                fi
                exit 1
              '';
            }
          );
        };
      };
    };

    timers.docker-gc = {
      description = "Docker garbage collection timer";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "weekly";
        Persistent = true;
      };
    };
  };

  users.groups.docker = { };

  environment.variables = {
    DOCKER_BUILDKIT = "1";
    BUILDKIT_PROGRESS = "auto";
  };

  # Create empty docker config for root to prevent credential helper errors
  # (prevents "GDBus.Error:org.freedesktop.DBus.Error.ServiceUnknown" when pulling images as systemd services)
  systemd.tmpfiles.rules = [
    "d /root/.docker 0700 root root -"
    "f /root/.docker/config.json 0600 root root - {}"
  ];

}
