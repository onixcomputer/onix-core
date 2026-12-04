## Why

When a recipient already has the exact base artifact, recompressing an entire related release wastes transfer and storage bytes. The installed Zstandard can reuse bytes from that base when producing a checked delta.

## What changes

Add opt-in bounded presets and a hash-verified usage recipe for related artifacts on the Mac Pro. Use one compression worker for the delta and keep ordinary archives, hardware settings and existing commands unchanged.
