## Reuse

After the existing root, ESP, loader, and recovery checks and under the existing lock, compare each source image with its target in the selected inactive slot using `cmp -s`. Reuse only byte-identical files; a missing, differing, or unreadable destination uses the existing copy path. A failed copy still aborts before the menu changes. Keep both `sync -f` barriers, the atomic GRUB menu rename, and the same-generation fast path.

## Qualification

Exercise the staged helper from the built boot hook with real image bytes in a disposable directory. A missing image must be copied, a same-size wrong image replaced, and a matching image left untouched. Compare the candidate kernel, initrd, firmware, and management inputs with the running generation. Switch via Clan from main, then verify the new menu and selected slot, prior slot bytes, unchanged image timestamps, EFI partition writes, pinned SSH, and the unchanged boot ID and rescue files.
