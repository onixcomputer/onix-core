{ config, lib, ... }:
let
  useZram = config.zramSwap.enable;
in
{
  # zswap is a compressed RAM writeback cache that intercepts swap-out BEFORE
  # the swap device layer — including /dev/zram0. Enabling both zswap and
  # zramSwap causes RAM-to-RAM double-compression and pins up to
  # max_pool_percent (default 20% of RAM) in zswap when shrinker_enabled=N.
  #
  # - When zramSwap is enabled: disable zswap (boot param + live tmpfiles
  #   sync) and enable the shrinker so any preexisting zswap pages drain
  #   cleanly under pressure without waiting for a reboot.
  # - When zramSwap is disabled (disk-backed swap only): enable zswap with
  #   lz4 and shrinker_enabled=1 via kernelParams (zswap is built-in, not a
  #   loadable module, so extraModprobeConfig options are ignored, and z3fold
  #   was removed in Linux 6.15+ in favor of zsmalloc).

  boot = lib.mkMerge [
    (lib.mkIf useZram {
      kernelParams = [
        "zswap.enabled=0"
      ];
    })
    (lib.mkIf (!useZram) {
      kernelParams = [
        "zswap.enabled=1"
        "zswap.compressor=lz4"
        "zswap.shrinker_enabled=1"
      ];
      kernelModules = [
        "lz4"
        "lz4_compress"
      ];
    })
  ];

  systemd.tmpfiles.rules = lib.mkMerge [
    (lib.mkIf useZram [
      "w- /sys/module/zswap/parameters/enabled - - - - 0"
      "w- /sys/module/zswap/parameters/shrinker_enabled - - - - 1"
    ])
    (lib.mkIf (!useZram) [
      "w- /sys/module/zswap/parameters/enabled - - - - 1"
      "w- /sys/module/zswap/parameters/shrinker_enabled - - - - 1"
    ])
  ];
}
