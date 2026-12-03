## Placement

`macproavd0.slice` uses platform `287080000.avd`; `macproavd1.slice` uses `2287080000.avd`. Both allow the existing Asahi render device. Use existing udev `by-path` aliases for both halves of each pair rather than probing order. Device cgroup limits do not grant Unix permissions. No caller is moved by default.

An operator who already administers systemd can run one job in each slice. The command below leaves output as VA-API surfaces and reads a fixture accessible to the transient job. Use a different input and `macproavd1.slice` for the second job. For access and pixel download details, see [media decode](../mac-pro-media-decode/design.md).

```sh
systemd-run --wait --pipe --collect --slice=macproavd0.slice \
  -p DynamicUser=yes -p 'SupplementaryGroups=video render' \
  -p NoNewPrivileges=yes -p ProtectSystem=strict -p ProtectHome=yes -p PrivateNetwork=yes \
  /run/current-system/sw/bin/ffmpeg -nostdin -xerror \
  -hwaccel vaapi -hwaccel_device /dev/dri/renderD128 -hwaccel_output_format vaapi \
  -i /absolute/path/to/readable-input.webm -map 0:v:0 -an -f null -
```

### Run two complete previews

Run one job in `macproavd0.slice` and one in `macproavd1.slice` at the same time. On the Mac, an operator who administers systemd can use the launcher below with an existing **non-root** media identity. Set `media_user` to that identity; it must already be able to read the inputs and write the chosen outputs. The `video` and `render` groups apply only to the transient job. No account or device permission needs to change.

```sh
preview_in_slice() (
  slice=$1; shift
  uid=$(id -u "${media_user:?Set media_user to an existing non-root identity}") || exit
  if [ "$uid" -eq 0 ]; then
    printf '%s\n' 'Run previews as a non-root identity.' >&2
    exit 1
  fi
  systemd-run --wait --pipe --collect --expand-environment=no \
    --slice="$slice" --uid="$uid" \
    -p 'SupplementaryGroups=video render' -p NoNewPrivileges=yes -p PrivateNetwork=yes \
    --setenv=VK_DRIVER_FILES=/run/opengl-driver/share/vulkan/icd.d/asahi_icd.aarch64.json \
    /run/current-system/sw/bin/ffmpeg-asahi -nostdin -xerror -n \
    -hwaccel vaapi -hwaccel_device /dev/dri/renderD128 -hwaccel_output_format vaapi "$@"
)
```

Use `preview_in_slice macproavd0.slice` followed by the arguments from `-i` onward in the [SDR recipe](../mac-pro-preview-tool/design.md). In a second terminal, use `preview_in_slice macproavd1.slice` with the [PQ HDR recipe](../mac-pro-hdr-preview/design.md). Use readable absolute input paths and distinct absolute `.mp4` output paths; `-n` refuses to overwrite. The GPU handles scaling or tone mapping, and libx264 still encodes on the CPU. Splitting jobs helps concurrent throughput, not the speed of a single job.

## Qualification and cutover

Compare two parallel processes with all media devices visible against two isolated pairs using the same fixture, codecs, privileges, and process-start barrier. Use untraced ABBA arms for throughput, independent `VIDIOC_STREAMON` traces for physical placement, and per-frame SHA-256 comparison to software for pixel parity. Require at least 35% aggregate improvement, 30 fps per split stream, and no more than 15% extra CPU time per frame. Prebuild the exact Mac-only generation; retain the active kernel, initrd, driver, device permissions, pinned SSH, routes, and previous boot slot. After the Clan switch, repeat the comparison with the installed slices and no per-job device override. Do not score software fallback.
