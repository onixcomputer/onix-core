# Tasks

## 1. Revert the parameter

- [ ] [serial] Remove the entry, build, and verify the generation's kernel-params. r[onix.britton-mac-pro.apst-off]
- [x] [serial] Deploy generation 178 through Clan and verify the installed command line.
  - `onix-deploy --backend clan` activated `e0de57b987c8` as generation 178 in the first boot slot without a reboot or new failed units. The deployed `kernel-params` no longer contains the APST option; the running kernel keeps it until the next boot, where it is inert anyway.
  - The post-reboot check that motivated the revert: with the parameter active, 64 KiB reads after 150 ms without IO measured 877-902 us (sleep and busy-spin arms), against 166-173 us back-to-back.

## Verification

- [ ] The deployed generation's kernel-params no longer contains the APST option; no reboot is required to remove an inert parameter.
