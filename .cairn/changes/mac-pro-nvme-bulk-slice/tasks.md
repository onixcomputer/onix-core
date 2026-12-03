## Mac Pro NVMe bulk-read placement

- [x] [serial] Screen root NVMe scheduler choices and background bandwidth caps. r[onix.britton-mac-pro.nvme-bulk-slice]
  - `mq-deadline` with `fifo_batch=16` had the lowest loaded median p99 (3.162 ms) in four rotated blocks. `fifo_batch=4` yielded 3.260 ms; `kyber` and `none` both yielded 3.195 ms. Kept the original scheduler, batch, and read-ahead.
  - In three separate rotated cgroup trials, the 6 GB/s cap changed foreground IOPS from 775 to 2,002, foreground p99 from 3.260 to 2.867 ms, and bulk rate from 7.133 to 5.998 GB/s. The 6.5 GB/s cap reached only 1,414 foreground IOPS.
- [x] [serial] Repeat the selected cap in fresh paired trials and build the exact AArch64 candidate. r[onix.britton-mac-pro.nvme-bulk-slice]
  - Three fresh pairs cleared all admission margins: 820 to 2,060 foreground IOPS, p99 of 3.129 to 2.769 ms, p99.9 of 3.686 to 3.326 ms, and bulk reads of 7.133 to 5.992 GB/s. The cgroup reported the expected read-only cap on the whole namespace.
  - The `y4xlnphh6j7djpkmpdk9w3d7l34s0i3q` candidate kept the kernel, initrd, firmware, system packages, pinned management, read-ahead unit, efficiency-core slice, and video slices. `nixfmt` passed and no existing unit pulls in the new slice.
- [ ] [serial] Switch through Clan from main, then qualify the installed slice and retained boot and storage health. r[onix.britton-mac-pro.nvme-bulk-slice]
