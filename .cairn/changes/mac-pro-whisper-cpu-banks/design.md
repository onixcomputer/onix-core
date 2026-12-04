## Operator use

Use a trusted local English-only Whisper model and two independent audio files. In Bash:

```bash
(
  unset GGML_BACKEND_PATH GGML_CPU_REPACK GOMP_CPU_AFFINITY OMP_PROC_BIND OMP_PLACES
  export OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1
  mapfile -t opts < /etc/mac-pro-whisper-pair.opts || exit
  out=$(mktemp -d) || exit
  taskset -c 4-11 /etc/mac-pro-whisper-cli "${opts[@]}" --model ./model.en.bin \
    --output-json --output-file "$out/first" --file ./first.wav &
  first=$!
  taskset -c 16-23 /etc/mac-pro-whisper-cli "${opts[@]}" --model ./model.en.bin \
    --output-json --output-file "$out/second" --file ./second.flac &
  second=$!
  ok=1
  wait "$first" || ok=0
  wait "$second" || ok=0
  [ "$ok" -eq 1 ] && printf '%s\n' "$out"
)
```

Consume the two JSON files only if both jobs succeed. The masks constrain the process trees, but do not reserve the cores. Both jobs use CPU-only decode with one processor, four compute threads and temperature fallback disabled. Two jobs load separate model instances; use a single batch if memory is more important than completion time. No network service, model download, or stock CLI behavior changes.

## Qualification

Use the official digest-pinned tiny.en and base.en GGML files, the v1.9.5 whisper.cpp JFK WAV, and the public Narsil/asr_dummy 1.flac. Rotate four runs: one process with both inputs, two sequential processes, two concurrent unpinned processes, and the paired banks. Hold the options and OpenMP/OpenBLAS environment identical. Verify physical CPU dispatch with NEON, both masks, the expected clip count and byte-exact canonical text, timestamps and offsets.

Require 28% lower median elapsed than either serial path, at most 15% more summed CPU time than either, and summed process peak RSS within 15% of the two-process serial sum and below 1280 MiB. Against unpinned jobs require at most 3% added wall time and either 5% lower wall or 10% lower CPU. Include full process startup in timings. Repeat from the exact staged generation and after activation; remove all proof fixtures.
