## Operator use

Use a trusted local GGUF and two distinct prompt files. Run in Bash:

```bash
mapfile -t opts < /etc/mac-pro-llama-cpu-pair.opts && out=$(mktemp -d) && {
  OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 taskset -c 4-11 /etc/mac-pro-llama-completion "${opts[@]}" \
    -m ./model.gguf -f ./first.txt -n 48 --no-conversation --no-display-prompt > "$out/first.txt" &
  first=$!
  OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 taskset -c 16-23 /etc/mac-pro-llama-completion "${opts[@]}" \
    -m ./model.gguf -f ./second.txt -n 48 --no-conversation --no-display-prompt > "$out/second.txt" &
  second=$!
  ok=1
  wait "$first" || ok=0
  wait "$second" || ok=0
  [ "$ok" -eq 1 ] && printf '%s\n' "$out"
}
```

Both jobs must succeed before consuming their outputs. The masks constrain these two process trees, not other users of the CPUs. This is an opt-in CPU-only local-file workflow: it does not run a server or fetch weights. The preset is not a replacement for stock single-job inference; changing thread counts can change greedy answers.

## Qualification

Use checksum-pinned TinyStories 15M and Qwen2.5-0.5B-Instruct Q4_0 GGUF fixtures. For each, compare two different prompts run serially, concurrently unpinned and concurrently on CPUs 4–11 and 16–23. Hold eight token and eight batch threads, model bytes, fixed greedy sampling, context and output token count constant. The proof sets OpenMP and OpenBLAS helper counts to one and clears ambient llama/backend overrides. Alternate four runs per arm; compare pair wall time including model startup, summed process CPU and the sum of the two per-process peak RSS readings. Require banked time at least 25% lower than serial, at most 12% more CPU, and at most 10% more summed RSS below 1792 MiB. Check the CPU-only backend reporting NEON, DOTPROD and repacking, the effective launch masks, prompt/decode counts and identical per-prompt answer digests. Repeat with the exact option bytes and installed executable. Fixture models are not part of the generation.

Fixture sources: [TinyStories 15M Q4_0](https://huggingface.co/ggml-org/models-moved/resolve/499bc8821c6b12b4e53c5bffcb21ec206f212d81/tinyllamas/stories15M-q4_0.gguf) (SHA-256 `66967fbece6dbe97886593fdbb73589584927e29119ec31f08090732d1861739`) and [Qwen2.5-0.5B-Instruct Q4_0](https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/9217f5db79a29953eb74d5343926648285ec7e67/qwen2.5-0.5b-instruct-q4_0.gguf) (SHA-256 `7671c0c304e6ce5a7fc577bcb12aba01e2c155cc2efd29b2213c95b18edaf6ed`).
