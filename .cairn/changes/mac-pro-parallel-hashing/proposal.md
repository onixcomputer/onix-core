## Why

A single BLAKE3 worker cannot keep up with the Mac Pro's Apple NVMe on large files. Parallel hashing on the M2 Ultra can reduce integrity-check time without changing the digest.

## What changes

Expose the stock native `b3sum` on this Mac and document the measured worker count for disk-backed files. Keep existing SHA-256 workflows, CPU policy, and storage settings unchanged.
