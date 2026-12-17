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
{
  p2p-builder-pool = {
    service = "p2p-builder-pool",
    roles.peer = {
      machines = {
        # Framework Desktop Ryzen AI MAX+ 395 (16C/32T, 128 GiB unified RAM, live OnixOS-cutover host).
        aspen2 = peer 4 "8G" 2,
        # Ryzen AI MAX+ 395 (16C/32T, 128 GiB unified RAM, daily driver): conservative cgroup lending caps.
        aspen3 = peer 4 "8G" 2,
        # Ryzen 9 9950X3D (16C/32T, 60 GiB RAM, hosts qwen38-p150x2): bounded 8G cgroup lending cap.
        britton-desktop = peer 8 "8G" 2,
      },
    },
  },
}
