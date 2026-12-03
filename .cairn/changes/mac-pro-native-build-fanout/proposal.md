## Why

The Mac Pro advertises three workers per local Nix build and admits six builds. In a native compile trial, a fourth worker per build improved completion time while the daemon's existing CPU weight preserved foreground responsiveness.

## What changes

Set the Mac Pro's Nix default to four cores per build. Keep the six-job budget, daemon CPU weight, affinity, I/O settings, and all other machines unchanged.
