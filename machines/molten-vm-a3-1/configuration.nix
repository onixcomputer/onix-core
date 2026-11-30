# molten-vm-a3-1 — molten raft cohort guest VM on aspen3 (docs/molten-raft-cohort.md).
#
# Cloud Hypervisor direct kernel boot; deployed with `clan machines update molten-vm-a3-1`
# after the host is deployed and the guest image is bootstrapped. Everything
# else comes from the cloud-hypervisor-guest and molten-raft-cohort tags.
{
  nixpkgs.hostPlatform = "x86_64-linux";
  networking.hostName = "molten-vm-a3-1";
  system.stateVersion = "26.05";
}
