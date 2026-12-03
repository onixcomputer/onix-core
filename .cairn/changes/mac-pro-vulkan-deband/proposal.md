## Why

Debanding 4K SDR sources in software consumes several M2 Ultra CPU cores. Running the filter through the existing Apple Vulkan driver keeps up with 30 fps video using much less process CPU, at the cost of higher elapsed time on an idle host.

## What changes

Expose one opt-in libplacebo debanding preset at `/etc/ffmpeg-asahi/sdr-deband.filter`. Use the existing FFmpeg and Honeykrisp driver. Leave existing decoder launchers, filters, permissions, and defaults unchanged.
