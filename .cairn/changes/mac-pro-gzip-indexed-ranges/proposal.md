## Why

Repeated reads of late byte ranges in a gzip archive redo much of the same decoding. The Mac Pro's existing native rapidgzip can build a compact sidecar once and use its restart points for subsequent reads without rewriting the archive.

## What changes

Expose the existing rapidgzip binary and two Mac-only presets: verified index generation and two-worker range extraction. Leave full restores, shell commands on PATH, boot, and storage policy unchanged.
