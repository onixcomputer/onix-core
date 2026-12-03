## Why

Fixed-thread software H.264 encoding has higher elapsed time when worker threads can land on the M2 Ultra's slower Blizzard cores. Give latency-sensitive CPU work an explicit way to use the sixteen Avalanche cores.

## What changes

Add the opt-in `macproperformance.slice` to `britton-mac-pro`. Do not move existing services, reserve cores, or alter CPU frequency, NVMe, or decoder policy. Deploy from main through Clan after qualifying output parity and speed on the live hardware.
