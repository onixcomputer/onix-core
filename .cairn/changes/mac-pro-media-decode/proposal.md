## Why

The Mac Pro's Asahi VA-API driver is active, but its system profile lacks an operator CLI. Hardware VP9 decoding can free host CPU capacity for builds or inference while retaining real-time 4K throughput.

## What changes

Install pinned FFmpeg and `vainfo` on the Mac Pro only. Keep hardware decode explicit; do not change FFmpeg defaults, the driver, or any device permissions.

## Impact

The hardware path reduces CPU time, not necessarily wall time. The 4K software fixture decoded faster with eight threads. No service, listener, global libva environment, or new media-device access is introduced.
