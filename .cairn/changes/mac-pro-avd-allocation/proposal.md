## Why

Concurrent FFmpeg jobs can both pick the first Apple Video Decoder even though the Mac Pro exposes two physical engines. The existing device-restricted slices fix this only when an operator manually assigns each job.

## What changes

Install an opt-in `mac-pro-avd-run` launcher that assigns one invocation per engine without changing stock FFmpeg, the manual slices, device permissions, or boot policy. A third invocation returns busy rather than silently sharing an engine. No service starts by default.
