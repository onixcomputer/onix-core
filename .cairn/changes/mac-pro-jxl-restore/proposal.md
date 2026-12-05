## Why

The restore half of `mac-pro-jpeg-xl` decodes with two threads. Measured on a 24MP reconstructed-JPEG archive, eight threads restore in 62% of the two-thread time with byte-identical output, 3 MiB more RSS and 25% more CPU; restores dominate the preview path's latency once an archive exists.

## What Changes

- Decode with `--num_threads=8` instead of 2.
- Nothing else changes: bank selector, JPEG-reconstruction flags, the pack path and validation stay.

## Impact

- Affected spec: banked JPEG XL.
- Restores get the measured latency cut; pack remains as qualified.
