# molten-vm-a1-2 — molten raft cohort guest VM on aspen1 (docs/molten-raft-cohort.md).
#
# Cloud Hypervisor direct kernel boot; deployed with `clan machines update molten-vm-a1-2`
# after the host is deployed and the guest image is bootstrapped. Everything
# else comes from the cloud-hypervisor-guest and molten-raft-cohort tags.
{
  nixpkgs.hostPlatform = "x86_64-linux";
  networking.hostName = "molten-vm-a1-2";
  system.stateVersion = "26.05";
}
