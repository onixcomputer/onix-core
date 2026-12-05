## Why

The banked HEVC launcher always used eight frame threads. That is right for 4K, but at 1080p it costs 42% more wall time and about twice the CPU and memory than a four-frame-thread pool on the same bank. Small frames do not need eight concurrent frames in flight.

## Scope

Tune the existing `mac-pro-x265` launcher in place. Keep stock FFmpeg, the paired HEVC slices, the other launchers and presets, CPU policy and boot unchanged.
