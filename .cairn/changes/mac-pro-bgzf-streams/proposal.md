## Why

For new seekable archives, producing a regular gzip stream and then building a range index requires a second full pass. BGZF writes independently decodable gzip blocks and their index together, so byte-range reads can start at a nearby block.

## What changes

Expose the locked native `bgzip` and a four-worker binary packing preset on the Mac Pro. Ordinary `gzip` can still read the entire output. Leave the existing gzip commands, indexed reads for legacy gzip files, and host policy unchanged.
