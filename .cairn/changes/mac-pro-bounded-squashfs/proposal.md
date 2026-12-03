## Why

Building read-only package images with one compression worker leaves M2 Ultra cores idle. A small explicit worker budget can improve throughput without taking the full machine or changing the image bytes.

## What changes

Expose the locked AArch64 SquashFS tools on the Mac Pro and qualify two-worker Zstandard image creation. Leave tool defaults, kernel filesystem support, mounts, boot and service policy unchanged.
