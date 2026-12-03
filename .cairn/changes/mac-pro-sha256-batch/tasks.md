## Mac Pro SHA-256 batch

- [x] [serial] Screen two, four and eight workers on equal and uneven RAM-resident file sets. r[onix.britton-mac-pro.sha256-batch]
  - Four rotated runs per arm gave stock → four-worker medians of 977.430 → 302.497 ms (equal) and 989.799 → 353.645 ms (uneven). Four was the smallest budget that exceeded 2.5× in both layouts. Eight reduced elapsed time further at the cost of doubling concurrent workers. Each manifest matched stock bytes.
- [x] [serial] Build the exact Mac-only generation and qualify ordering, failure handling and both timing gates. r[onix.britton-mac-pro.sha256-batch]
  - The `sqwpl48n` toplevel adds only `mac-pro-sha256sum` among profile commands. Stock `sha256sum` and `xargs`, kernel, initrd, firmware, EFI hook, mounts, Nix settings, resource slices and management inputs matched generation 46. Targeted `nixfmt` and launcher build checks passed.
  - Four rotated samples per arm gave 961.715 → 313.723 ms for equal files and 988.628 → 342.969 ms for uneven files. Aggregate CPU ratios were 1.228 and 1.138. Both large manifests matched stock bytes, and the unprivileged launcher preserved argument order, repeated paths and special characters. Stock strict verification passed; absent or unreadable files produced an error and no manifest lines.
- [ ] [serial] Activate through Clan from main and verify the installed command and EFI recovery. r[onix.britton-mac-pro.sha256-batch]
