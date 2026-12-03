## Why

Long lossless audio encodes can use multiple M2 Ultra cores without changing the decoded samples or buying throughput at the expense of compression. The pinned FLAC encoder's worker count is caller-selectable.

## What changes

Install the locked AArch64 `flac` and `metaflac` commands on the Mac Pro. Qualify two workers for verified high-compression encodes. Leave the encoder's stock defaults, existing media commands, CPU policies, storage and services unchanged.
