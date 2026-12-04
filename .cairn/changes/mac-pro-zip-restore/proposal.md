## Why

ZIP bundles with many independent Deflate members can keep four Mac Pro performance cores busy during restore instead of decoding on one core.

## What changes

Expose the locked native RIPUnzip executable on the Mac Pro and qualify a four-worker recipe for trusted local bundles. Leave the existing ZIP commands, system profile, services and boot policy unchanged.
