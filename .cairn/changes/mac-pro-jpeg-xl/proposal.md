## Why

Two concurrent lossless JPEG XL transcodes can use the Mac Pro's disjoint P-core banks instead of competing with machine-wide automatic worker pools. The qualified placement cuts aggregate process CPU time without increasing paired latency materially or changing the reconstructed JPEG bytes.

## What changes

Add a Mac-only, opt-in JPEG archive command using the locked JPEG XL tools and existing CPU bank definitions. Keep default image and video commands, existing slices, boot, and management unchanged.
