## Why

Short-lived processes that map large, resident files repeatedly still pay to populate their own page tables. The Mac Pro can map a pre-sized tmpfs file with 32 MiB pages instead of the normal 16 KiB pages, sharply reducing first-touch faults. The warmed page-stride loop did not improve, so this is not a global memory tuning change.

## What changes

Declare an 8 GiB opt-in scratch filesystem using `huge=within_size` for large mapped data. Leave it unmounted until requested. Keep the root filesystem, normal RAM build workspace, global transparent huge page policy, and other mounts unchanged.
