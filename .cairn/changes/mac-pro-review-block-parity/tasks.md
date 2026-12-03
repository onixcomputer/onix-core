## Mac Pro reviewer block parity

- [x] [serial] Implement complete-block admission and check crossing, exact-boundary, and sub-block matches. r[onix.britton-mac-pro.review-kv] r[onix.britton-mac-pro.review-working-set]
  - Two of the four boundary tests fail with the old admission rule; all four pass with complete-block reuse.
- [x] [serial] Build the candidate package and check default-budget token parity, reuse offsets, and retained memory on the M2 Ultra. r[onix.britton-mac-pro.review-kv] r[onix.britton-mac-pro.review-working-set]
  - The exact built candidate matched uncached tokens and text on all 12 requests, including the 74-token regression and 128-token long replies. It reused 512, 2560, or 5632 tokens, evicted the least recently used history as expected, and retained at most 1396703232 bytes.
- [ ] [serial] Pin the published package, verify the candidate system, and qualify Clan activation and the restricted login. r[onix.britton-mac-pro.review-kv]
  - Local package commit `afe8b3e0f113e31233efd9a8ecddf197519989aa`. A Mac Pro closure built with a local input override and resolved the restricted wrapper to that exact package. Kernel, initrd, preview executable and preset, and both authorized-key paths were identical. Effective SSH policy differed only in the reviewer wrapper path. No package publication, production pin update, or activation was run.
