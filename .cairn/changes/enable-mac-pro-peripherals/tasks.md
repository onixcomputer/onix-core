## Mac Pro enablement

- [x] [serial] Enable the Asahi VA-API userspace backend and prove VP9 hardware decode with the active driver path. r[onix.britton-mac-pro.avd]
  - `vainfo` opened the installed `asahi_drv_video.so` on `renderD128`. FFmpeg produced eight `vaapi` frames (737,280 NV12 bytes), identical to the software reference. No software fallback was accepted.
- [x] [serial] Supply the regulatory database and requested Realtek firmware and verify the live search path without rebinding the USB NIC. r[onix.britton-mac-pro.peripheral-firmware]
  - The live kernel search path contains the hash-verified signed database and the requested RTL8153B-2 blob. USB ifindex, carrier and default route stayed unchanged. No adapter reprobe or Wi-Fi association was attempted; firmware use on the next probe is not yet verified.
- [x] [serial] Activate through pinned Clan SSH over Tailscale and verify the unchanged kernel, management link and rescue entry. r[onix.britton-mac-pro.avd] r[onix.britton-mac-pro.peripheral-firmware]
  - `system-5-link` (`8fy2gfmqjx9blikas6g7yi36c9jzsxa2`) is active. The kernel is byte-identical; all 2,152 initrd entries matched after normalizing the regenerated module store path and its symlinks. Slot 2 matches the candidate; the prior profile and slot 1, loaders, firmware archive, and rescue menus were preserved. Installed GRUB passed syntax validation. Fresh pinned Tailscale SSH worked with the same boot ID.
