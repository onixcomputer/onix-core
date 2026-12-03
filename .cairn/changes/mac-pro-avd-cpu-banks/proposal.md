## Why

The two Apple video decoders run separate jobs, but their H.264 encoders share all 24 CPUs. Paired previews spend less CPU time when each transient job uses a different bank of eight Avalanche cores.

## What changes

Add `--cpu-bank` to the opt-in H.264 preview launcher. The existing decoder allocator selects both the hardware decoder and its CPU bank. Keep the default placement, encoder arguments, device rules, shader-cache behavior and other preview modes unchanged.
