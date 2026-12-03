## Why

Reading a large file once through the buffered path can leave the entire file cached even when it will not be reused. The internal Apple NVMe can maintain most of its cold sequential throughput with a larger direct read, without leaving the input resident in the page cache.

## What changes

Offer an unprivileged, opt-in `mac-pro-nvme-read` command for one-pass reads of regular files on the internal root filesystem. Request direct I/O in 64 MiB blocks and stream to stdout. Do not change stock commands, scheduler, queue defaults or mounts.
