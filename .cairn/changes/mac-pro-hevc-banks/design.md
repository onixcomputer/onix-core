## Operator use

From an account authorized to start system services, run this once per input, with distinct output paths and `bank=0` for one job and `bank=1` for the other. Start the jobs concurrently.

```sh
bank=0 input=first.mkv output=first-hevc.mkv pix_fmt=yuv420p
budget=$(cat /etc/ffmpeg-asahi/hevc-pair.params) &&
  sudo systemd-run --wait --pipe --collect --service-type=exec \
    --slice="macprohevc${bank}.slice" --uid="$(id -u)" --gid="$(id -g)" \
    --working-directory="$PWD" -- /run/current-system/sw/bin/ffmpeg-asahi \
    -nostdin -n -i "$input" -map 0:v:0 -an -c:v libx265 -preset fast -crf 24 \
    -pix_fmt "$pix_fmt" -x265-params "$budget" "$output"
```

Use `yuv420p10le` for Main 10. The example encodes video only; set color metadata from the source when it is not supplied by the input. The params file is the value of `-x265-params`; it only sets pool and frame-thread counts. The kernel cpuset, not `taskset` or the pool count, confines the job to CPUs `4-11` or `16-23`. Other processes can still run on those cores. Unflagged commands and existing AVD preview jobs keep their current behavior.

## Qualification

Use two concurrent 120-frame 1080p software encodes per run, one motion fixture and one seeded texture fixture. Test Main at 30 fps and Main 10 at 60 fps, with `fast`, CRF 24, limited-range BT.709 and the same installed binary. Rotate four stock versus tuned pairs from private RAM; count both completions and sum process CPU time and peak RSS. Require at least 15% less median CPU time and no more than 5% elapsed regression, 10% higher peak RSS or 2% encoded size growth for either workload. Require identical decoded sample digests, 120 frames per output, matching format, geometry, cadence and HEVC VUI, native NEON dispatch, and readbacks of disjoint effective masks, eight workers and four frame threads. Stage the built budget with kernel-enforced masks, repeat with the installed preset, and exercise an actual software encode through each installed slice as an unprivileged user.
