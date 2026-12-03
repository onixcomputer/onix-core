## Why

On the Mac Pro's 16 KiB kernel, dense advised anonymous mappings smaller than 32 MiB fall back to base pages. Allowing 128 KiB folios for those hints reduced minor faults eightfold and cut first-touch time. Larger 2 MiB folios saved slightly more time but used 128 times as much resident memory in the sparse control.

## What changes

Install an opt-in `mac-pro-mthp-128k.service` on `britton-mac-pro`. Starting it changes only the 128 KiB anonymous policy from `never` to `madvise`; stopping it restores the original value when the unit still owns it. Leave the service inactive at boot and after initial deployment. Preserve other page sizes, tmpfs policy, and unhinted behavior.
