# A physical host of Aspen's live Raft cohort (docs/molten-raft-cohort.md):
# britton-desktop, aspen1 and aspen3 each run cohort guests as Cloud
# Hypervisor VMs on their own VM subnet (cloud-hypervisor-host tag).
#
# This tag
#   - routes the other hosts' VM subnets via their LAN addresses (no NAT);
#   - admits, across br-chv, only member-to-member UDP 7400/7600 and TCP 7500
#     between VM subnets, and SSH and TCP 7500 from the controller host;
#   - keeps the host from sleeping (a sleeping host pauses its voters);
#   - keeps its guests' memory resident and puts their CPU share ahead of
#     other work on the host;
#   - declares the controller's client key, and guards the operator's two
#     never-deployed clan secrets (modules/molten-cohort/host-generators.nix).
# Policy: inventory/tags/molten-raft-cohort.json and
# inventory/tags/cloud-hypervisor-host.json.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  cohort = import ../../modules/molten-cohort/lib.nix {
    inherit lib;
    inherit (inputs) self;
  };
  inherit (cohort) policy network;

  hostname = config.networking.hostName;
  hostPolicy = policy.hosts.${hostname} or null;
  net = network.hosts.${hostname} or null;
  ready = hostPolicy != null && net != null;

  otherHosts = lib.filter (host: host != hostname) cohort.hostNames;
  routeCommands = map (
    host:
    "ip route replace ${cohort.vmSubnetOf host} via ${
      network.hosts.${host}.lanAddress
    } dev ${net.lanIface}"
  ) otherHosts;
  routeScript = pkgs.writeShellApplication {
    name = "molten-cohort-routes";
    runtimeInputs = [ pkgs.iproute2 ];
    text = lib.concatStringsSep "\n" routeCommands;
  };

  subnets = "{ ${lib.concatStringsSep ", " cohort.vmSubnets} }";
  inherit (policy) ports;

  localGuests = cohort.guestsOf hostname;
  dhcpHosts = config.services.dnsmasq.settings.dhcp-host or [ ];
  guestChecks = map (
    guest:
    let
      inherit (policy.guests.${guest}) address;
    in
    {
      assertion =
        config.systemd.services ? "cloud-hypervisor-${guest}"
        && lib.any (entry: lib.hasSuffix ",${address}" entry) dhcpHosts
        && lib.hasPrefix "${net.vmPrefix}." address;
      message = ''
        molten-raft-cohort-host: guest ${guest} (${address}) needs a cloud-hypervisor-vm instance on
        ${hostname} in inventory/services/services.ncl whose guestIp is ${address}, inside
        ${hostname}'s VM subnet ${cohort.vmSubnetOf hostname}.
      '';
    }
  ) localGuests;

  guestAddresses = map (guest: policy.guests.${guest}.address) cohort.guestNames;
  cohortsKnown = lib.all (members: lib.all (member: policy.guests ? ${member}) members) (
    lib.attrValues policy.cohorts
  );

  sleepTargets = [
    "sleep"
    "suspend"
    "hibernate"
    "hybrid-sleep"
    "suspend-then-hibernate"
  ];
in
{
  imports = [ (import ../../modules/molten-cohort/host-generators.nix cohort) ];

  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = ready;
          message = ''
            The molten-raft-cohort-host tag needs ${hostname} in `hosts` of both
            inventory/tags/molten-raft-cohort.json and inventory/tags/cloud-hypervisor-host.json.
          '';
        }
        {
          assertion = cohortsKnown && policy.cohorts ? ${policy.activeCohort};
          message = "molten-raft-cohort: every cohort member must be a guest, and activeCohort must name a cohort.";
        }
        {
          assertion = lib.all (guest: policy.hosts ? ${policy.guests.${guest}.host}) cohort.guestNames;
          message = "molten-raft-cohort: every guest's host must be a cohort host.";
        }
        {
          assertion = lib.length (lib.unique guestAddresses) == lib.length guestAddresses;
          message = "molten-raft-cohort: guest addresses must be distinct.";
        }
        {
          assertion = lib.length (lib.unique (lib.attrValues ports)) == 3;
          message = "molten-raft-cohort: peer, client and public ports must be distinct.";
        }
        {
          assertion = lib.elem policy.workload [
            "register"
            "snapshot_catch_up"
          ];
          message = "molten-raft-cohort: workload must be register or snapshot_catch_up.";
        }
        {
          # Aspen caps a grant at 24 h; renewal must land well inside it.
          assertion = policy.grantLifetimeMs > 0 && policy.grantLifetimeMs <= 86400000;
          message = "molten-raft-cohort: grantLifetimeMs must be in (0, 86400000].";
        }
        {
          assertion =
            lib.elem policy.controller cohort.hostNames && lib.elem policy.approvalHost cohort.hostNames;
          message = "molten-raft-cohort: controller and approvalHost must be cohort hosts.";
        }
      ]
      ++ lib.optionals ready guestChecks;
    }

    (lib.mkIf ready {
      onix.cloudHypervisorHost.forwardRules = ''
        ip saddr ${subnets} ip daddr ${subnets} udp dport { ${toString ports.peer}, ${toString ports.client} } accept comment "molten raft cohort: member peer and client UDP"
        ip saddr ${subnets} ip daddr ${subnets} tcp dport ${toString ports.public} accept comment "molten raft cohort: member public endpoint"
        ip saddr ${cohort.controllerAddress} ip daddr ${subnets} tcp dport { 22, ${toString ports.public} } accept comment "molten raft cohort: controller SSH and public endpoint"
        ip saddr ${subnets} ip daddr ${subnets} icmp type echo-request accept comment "molten raft cohort: member RTT measurement (declared ping method)"
      '';

      # Static routes to the other hosts' VM subnets over the LAN. NetworkManager
      # owns the LAN interface, so reapply them whenever it comes up.
      systemd.services.molten-cohort-routes = {
        description = "Routes to the other molten cohort hosts' VM subnets";
        wantedBy = [ "multi-user.target" ];
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = lib.getExe routeScript;
        };
      };
      networking.networkmanager.dispatcherScripts = [
        {
          type = "basic";
          source = pkgs.writeShellScript "molten-cohort-routes-dispatch" ''
            if [ "$1" = ${lib.escapeShellArg net.lanIface} ]; then
              case "$2" in
                up | dhcp4-change) ${lib.getExe routeScript} ;;
              esac
            fi
          '';
        }
      ];
    })

    (lib.mkIf ready {
      # Swapped guest memory stalls a voter for as long as the host's disk takes
      # to fault it back in. On 2026-12-02 molten-vm-bd1 had 3.9 GB of its 4 GiB
      # swapped out on a memory-starved britton-desktop (60 GiB RAM, 43 GiB swap
      # in use), and its RTT under load reached p99 240 ms and max 946 ms against
      # the declared 10 ms and 100 ms; aspen1's and aspen3's guests had 2.2 GB and
      # 0.9 GB swapped from earlier pressure. A cohort guest never swaps
      # (memory.swap.max 0), is exempt from reclaim (memory.min infinity, bounded
      # by the VM's own memory size) and wins CPU contention on its host. The VM
      # units keep restartIfChanged = false, so this applies from each VM's next
      # start.
      systemd.services = lib.genAttrs (map (guest: "cloud-hypervisor-${guest}") localGuests) (_: {
        serviceConfig = {
          MemorySwapMax = 0;
          MemoryMin = "infinity";
          CPUWeight = 10000;
        };
      });
    })

    (lib.mkIf (hostPolicy.inhibitSleep or false) {
      # A sleeping host pauses its guests: a crash-stop outside the declared
      # failure model. aspen3 is a laptop.
      systemd.targets = lib.genAttrs sleepTargets (_: {
        enable = false;
      });
      services.logind.settings.Login = lib.mapAttrs (_: lib.mkForce) {
        HandleLidSwitch = "ignore";
        HandleLidSwitchDocked = "ignore";
        HandleLidSwitchExternalPower = "ignore";
        HandleSuspendKey = "ignore";
        HandleHibernateKey = "ignore";
        IdleAction = "ignore";
      };
    })
  ];
}
