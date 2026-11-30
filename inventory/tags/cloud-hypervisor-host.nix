# Cloud Hypervisor Host — routed, isolated networking for cloud-hypervisor guests.
#
# Provides:
# - KVM kernel modules and tun device
# - br-chv bridge owning this host's VM subnet gateway (<vmPrefix>.1/24, from
#   inventory/tags/cloud-hypervisor-host.json); all VM TAPs attach here
# - dnsmasq in DHCP-only mode on the bridge
# - IP forwarding with an isolation filter: traffic that enters or leaves
#   br-chv is dropped unless an allow rule admits it. This tag admits only
#   guest NTP egress (masqueraded); tags such as molten-raft-cohort-host add
#   their own rules through onix.cloudHypervisorHost.forwardRules. Guests reach
#   no host service but DHCP, and nothing else on the LAN, tailnet or WAN.
# - cloud-hypervisor and related tools
# - Legacy tap0 interface for RedoxOS development (also bridged)
#
# Per-VM TAP interfaces and DHCP reservations are added by the
# cloud-hypervisor-vm clan service module instances.
{
  config,
  pkgs,
  lib,
  ...
}:

let
  policy = builtins.fromJSON (builtins.readFile ./cloud-hypervisor-host.json);
  inherit (policy) bridge;
  hostname = config.networking.hostName;
  host = policy.hosts.${hostname} or null;
  prefix = host.vmPrefix;
  hostIp = "${prefix}.1";
  netmask = 24;
  subnet = "${prefix}.0/${toString netmask}";
  privateNets = "{ 10.0.0.0/8, 100.64.0.0/10, 172.16.0.0/12, 192.168.0.0/16 }";

  # Legacy RedoxOS TAP — kept for backward compat with redox flake.
  legacyTap = "tap0";
  legacyGuestIp = "${prefix}.2";
  legacyGuestMac = "52:54:00:12:34:56";
in
{
  options.onix.cloudHypervisorHost.forwardRules = lib.mkOption {
    type = lib.types.lines;
    default = "";
    description = ''
      nftables rules (inet family) evaluated for new connections that enter or
      leave the guest bridge. Accept what a tag needs; everything else is
      dropped.
    '';
  };

  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = host != null;
          message = ''
            The cloud-hypervisor-host tag needs ${hostname} in inventory/tags/cloud-hypervisor-host.json
            (its VM subnet prefix, LAN address and LAN interface).
          '';
        }
      ];
    }

    (lib.mkIf (host != null) {
      users.users.brittonr.extraGroups = [ "kvm" ];

      # --- Kernel ---

      # Only kvm-amd — all current cloud-hypervisor hosts are AMD.
      # Loading kvm-intel on AMD produces a noisy "VMX not supported" error.
      boot.kernelModules = [
        "kvm-amd"
        "tun"
      ];

      boot.kernel.sysctl = {
        "net.ipv4.ip_forward" = lib.mkDefault 1;
        "net.ipv4.conf.all.forwarding" = lib.mkDefault 1;
      };

      # --- Isolation ---

      networking = {
        # Guests get DHCP from the host and nothing else; the bridge is not
        # a trusted interface.
        firewall = {
          enable = true;
          interfaces.${bridge}.allowedUDPPorts = [ 67 ];
        };

        nftables.tables = {
          # policy accept: forwarded traffic that never touches the bridge
          # (docker, for one) is left to the chains that own it.
          cloud-hypervisor-forward = {
            family = "inet";
            content = ''
              chain forward {
                type filter hook forward priority filter; policy accept;
                iifname != "${bridge}" oifname != "${bridge}" accept
                ct state vmap { established : accept, related : accept, invalid : drop }
                jump guest-allow
                counter drop comment "cloud-hypervisor: unlisted guest traffic"
              }

              chain guest-allow {
                iifname "${bridge}" oifname "${host.lanIface}" ip saddr ${subnet} ip daddr != ${privateNets} udp dport 123 accept comment "cloud-hypervisor: guest NTP egress"
                ${config.onix.cloudHypervisorHost.forwardRules}
              }
            '';
          };

          # Only NTP egress is translated; routed guest traffic keeps its
          # source address.
          cloud-hypervisor-nat = {
            family = "ip";
            content = ''
              chain postrouting {
                type nat hook postrouting priority srcnat; policy accept;
                oifname "${host.lanIface}" ip saddr ${subnet} ip daddr != ${privateNets} udp dport 123 masquerade
              }
            '';
          };
        };
      };

      # --- Bridge + legacy TAP setup ---

      systemd.services.cloud-hypervisor-network = {
        description = "Cloud Hypervisor bridge and legacy TAP setup";
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" ];
        before = [ "network-online.target" ];

        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;

          ExecStart =
            let
              script = pkgs.writeShellApplication {
                name = "setup-cloud-hypervisor-network";
                runtimeInputs = [
                  pkgs.iproute2
                  pkgs.gnugrep
                ];
                text = ''
                  # Create the bridge if it doesn't exist.
                  if ! ip link show "${bridge}" &>/dev/null; then
                    ip link add name "${bridge}" type bridge
                  fi
                  ip link set "${bridge}" up

                  # Assign the gateway IP to the bridge (shared by all VMs).
                  if ! ip addr show "${bridge}" | grep -q '${hostIp}/${toString netmask}'; then
                    ip addr add ${hostIp}/${toString netmask} dev "${bridge}"
                  fi

                  # Legacy RedoxOS TAP — attach to the bridge.
                  if ! ip link show "${legacyTap}" &>/dev/null; then
                    ip tuntap add dev "${legacyTap}" mode tap user brittonr
                  fi
                  ip link set "${legacyTap}" master "${bridge}"
                  ip link set "${legacyTap}" up
                '';
              };
            in
            lib.getExe script;

          ExecStop =
            let
              script = pkgs.writeShellApplication {
                name = "teardown-cloud-hypervisor-network";
                runtimeInputs = [ pkgs.iproute2 ];
                text = ''
                  if ip link show "${legacyTap}" &>/dev/null; then
                    ip link delete "${legacyTap}"
                  fi
                  if ip link show "${bridge}" &>/dev/null; then
                    ip link delete "${bridge}"
                  fi
                '';
              };
            in
            lib.getExe script;
        };
      };

      # --- Packages ---

      environment.systemPackages = with pkgs; [
        cloud-hypervisor
        iproute2
        dnsmasq
        # modules/cloud-hypervisor-vm/bootstrap.sh with its tools; run as root
        # with TOPLEVEL set to a guest system copied into this store.
        (writeShellApplication {
          name = "cloud-hypervisor-bootstrap";
          runtimeInputs = [
            coreutils
            gptfdisk
            parted
            util-linux
            e2fsprogs
            nixos-install-tools
            git
            config.nix.package
            systemd
          ];
          text = builtins.readFile ../../modules/cloud-hypervisor-vm/bootstrap.sh;
        })
      ];

      # --- dnsmasq: DHCP-only on the bridge ---

      services.dnsmasq = {
        enable = true;
        resolveLocalQueries = false;
        settings = {
          # Listen only on the bridge — not on physical interfaces.
          interface = bridge;
          bind-dynamic = true;

          # Disable DNS — DHCP only.
          port = 0;

          # DHCP range covers the whole VM subnet.
          # Per-host reservations pin specific MACs to IPs.
          dhcp-range = "${prefix}.2,${prefix}.254,12h";

          # Legacy RedoxOS reservation.
          dhcp-host = [ "${legacyGuestMac},${legacyGuestIp}" ];

          # No DNS server option: guests have no DNS egress.
          dhcp-option = [ "option:router,${hostIp}" ];
        };
      };

      systemd.services.dnsmasq = {
        after = [ "cloud-hypervisor-network.service" ];
        wants = [ "cloud-hypervisor-network.service" ];
      };
    })
  ];
}
