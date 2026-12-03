## Why

A Clan generation that changes userspace alone still rewrites the Mac Pro's kernel and initrd to the inactive slot. Both slots already hold the same 99,597,830 payload bytes as generation 24. Avoid rewriting those bytes on the EFI partition when the next generation uses the same images.

## What changes

Compare each inactive-slot image to its Nix-store source before copying. Copy missing or different images as before. Keep slot alternation, the boot lock, durability barriers, and the rescue entry. Verify the next generation on the live Mac without rebooting.
