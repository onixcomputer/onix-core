## Why

A single large lossless AVIF encodes faster when libaom can work on several tiles concurrently on the Mac Pro's CPU. The worker count needs a bound because the larger pool can cost more CPU time for a smaller additional wall-time gain.

## What changes

Expose the locked AVIF encoder and a four-worker still-image preset on the Mac Pro only. Do not change existing commands, media defaults, video services or device policy.
