## Why

Paired SVT-AV1 previews use substantial CPU time while their two input decoders already run independently. On the Mac Pro, the CPU-side work uses fewer CPU seconds when each decoder slot is limited to its existing eight-core Avalanche bank.

## What changes

Allow `--cpu-bank` with the AV1 preset as well as H.264. Keep the preset, encoder configuration, default CPU placement, device isolation and shader-cache policy unchanged.
