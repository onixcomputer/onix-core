## Why

16-bit grayscale PNG batches can use multiple Avalanche cores for lossless compaction. They must retain the original samples, bit depth and display metadata; neither faster preview encoding nor the 8-bit RGBA settings tested here met their gates.

## What changes

Expose the locked `oxipng` command at `/etc/mac-pro-oxipng/bin/oxipng` on `britton-mac-pro` and document a bounded two-worker recipe for static 16-bit grayscale images. Leave existing encoders, profile commands, services, graphics, scheduling policy, boot and management inputs unchanged. Nothing runs automatically on the host.
