## GPU path

Keep the pinned Qwen3-4B model, MLX/Vulkan runtime and 512-token prefill chunks. Keep the previous prompt's KV rows through the penultimate token and match their token IDs against the next prompt, also excluding that prompt's final token. Reuse a match only at 512 tokens or longer. Trim all layers to the exact verified offset before appending the suffix. The final prompt token still goes through the normal sampling path. The 3 GiB bound, per-invocation scope and `--no-cache` bypass do not change.

## Qualification

On the physical G14D GPU, alternate the existing and candidate code against tracked medium and large documents that receive two different questions. Require exact greedy ID parity against both the prior code and uncached replay, physical Vulkan dispatch, at least 20% lower repeat first-token latency in both shapes, and no more than 5% regression in cold first-token/complete response time, repeat completion or peak/retained KV bytes. Probe identical requests, unrelated references and prompts shorter than a prefill block. Causal attention permits prefix reuse; the exact-ID result describes the tested model and inputs, not other models or every floating-point case.

## Activation and recovery

Prebuild the Mac-only closure and compare the kernel, initrd and effective SSH policy. Deploy from published `main` using `onix-deploy britton-mac-pro --backend clan`. Verify a fresh restricted review login and root login, current profile, boot ID, USB Ethernet priority, Tailscale, read-ahead and the prior boot slot and recovery files. Use the previous Clan generation if health checks fail.
