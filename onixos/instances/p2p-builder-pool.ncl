# Clan instance p2p-builder-pool (inventory/services/services.ncl), extended
# with aspen2 (live OnixOS-cutover host) and bounded per-host cgroup lending caps.
let peer = fun cpus memory jobs =>
  {
    settings = {
      prefer = 'here,
      admission_mode = 'quorum,
      quorum_min_builders = 2,
      lend_enable = true,
      lend_cpus = cpus,
      lend_memory = memory,
      lend_jobs = jobs,
    },
  }
in
let iroh_peer = fun cpus memory jobs =>
  {
    settings =
      (peer cpus memory jobs).settings
      & {
        daemon_binary = "/run/current-system/sw/bin/kiln",
        peers_file = "/etc/kiln/mantle-cas-peers.json",
      },
  }
in
{
  p2p-builder-pool = {
    service = "p2p-builder-pool",
    roles.peer = {
      machines = {
        # Framework Desktop Ryzen AI MAX+ 395 (16C/32T, 128 GiB unified RAM, live OnixOS-cutover host; stays on mantle-p2p-hook).
        aspen2 = peer 4 "8G" 2,
        # Ryzen AI MAX+ 395 (16C/32T, 128 GiB unified RAM, daily driver): conservative cgroup lending caps, live Iroh kiln pool daemon.
        aspen3 = iroh_peer 4 "8G" 2,
        # Ryzen 9 9950X3D (16C/32T, 60 GiB RAM, hosts qwen38-p150x2): bounded 8G cgroup lending cap, live Iroh kiln pool daemon.
        britton-desktop = iroh_peer 8 "8G" 2,
      },
    },
  },
}
