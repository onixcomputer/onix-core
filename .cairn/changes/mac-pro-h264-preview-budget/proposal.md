## Why

On the 24-core Mac Pro, two hardware-assisted previews use far more peak process memory when their software H.264 encoders size the thread count automatically. A bounded encoder leaves the Apple decode and GPU filters in use while reducing that footprint.

## What changes

Add an opt-in streaming mode to the existing AVD launcher with a bounded encoder for 1080p H.264 previews. Keep the original invocation, stock FFmpeg, device access, and workload defaults unchanged.
