## Why

Stock Zstandard doesn't use multiple decode workers for an ordinary single-frame stream. `pzstd` can decode independent frames in parallel, but its default worker count is the entire host. Concurrent archive jobs need a repeatable budget without replacing stock commands or changing existing archives.

## What changes

Expose an opt-in `mac-pro-zstd` stream command for the Mac Pro. Pack with eight level-3 compression workers and restore with four decode workers. Output remains readable by stock Zstandard; the launcher also restores ordinary Zstandard streams, without claiming parallel speedup for those streams. No services, default codec, mounts or kernel policies change.
