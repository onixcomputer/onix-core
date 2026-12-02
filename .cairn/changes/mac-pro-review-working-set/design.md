## Retention

Store at most two `(prompt IDs, layers, allocated bytes)` entries, oldest first. Search both entries for the longest causal match of at least 512 tokens; prefer the newest on ties. Remove the selected entry before mutating its layers. Continue to exclude the final prompt token and every generated token, trim every layer to the verified offset, and keep 512-token prefill. Evict from the front before appending if either count or combined byte limit would be exceeded. Report the total bytes retained between requests; transient active GPU memory is checked separately. `--no-cache` must retain nothing.

## Verification and switch

On the physical GPU, alternate two tracked references and compare stock, candidate, and uncached greedy IDs. Require at least 25% lower first-token and response medians on both returns, at most 5% regression on fresh requests and the existing consecutive hit, 3 GiB maximum combined retained KV, and at most 8 GiB peak active MLX memory on the fixtures. Check count and byte evictions. Prebuild the pinned AArch64 Mac closure, verify kernel, initrd, and effective SSH policy, then deploy from main through `onix-deploy --backend clan`. Repeat the alternating test with built launchers and verify pinned management, NVMe settings, the restricted login, and the previous boot slot.
