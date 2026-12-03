## Mac Pro reviewer block parity

- [x] [serial] Implement complete-block admission and check crossing, exact-boundary, and sub-block matches. r[onix.britton-mac-pro.review-kv] r[onix.britton-mac-pro.review-working-set]
  - Two of the four boundary tests fail with the old admission rule; all four pass with complete-block reuse.
- [x] [serial] Build the candidate package and check default-budget token parity, reuse offsets, and retained memory on the M2 Ultra. r[onix.britton-mac-pro.review-kv] r[onix.britton-mac-pro.review-working-set]
  - The exact built candidate matched uncached tokens and text on all 12 requests, including the 74-token regression and 128-token long replies. It reused 512, 2560, or 5632 tokens, evicted the least recently used history as expected, and retained at most 1396703232 bytes.
- [x] [serial] Pin the published package and verify the candidate system. r[onix.britton-mac-pro.review-kv]
  - GitHub and the canonical private Radicle ref were verified at `afe8b3e0f113e31233efd9a8ecddf197519989aa`; Radicle reported no seeds for peer replication. Only the direct `onixpkgs` lock node changed. The immutable pin evaluates to the existing verified Mac Pro closure. Its restricted wrapper targets the tested package, and the kernel, initrd, preview binary and preset, and both authorized-key paths are unchanged.
- [ ] [serial] Activate from clean `onix-core` main via Clan and qualify the restricted login and rollback slot. r[onix.britton-mac-pro.review-kv]
  - The prepared pin is in an isolated worktree. No switch was run; canonical main has unrelated work in progress.
