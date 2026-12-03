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

## Qualification and cutover

Compare two parallel processes with all media devices visible against two isolated pairs using the same fixture, codecs, privileges, and process-start barrier. Use untraced ABBA arms for throughput, independent `VIDIOC_STREAMON` traces for physical placement, and per-frame SHA-256 comparison to software for pixel parity. Require at least 35% aggregate improvement, 30 fps per split stream, and no more than 15% extra CPU time per frame. Prebuild the exact Mac-only generation; retain the active kernel, initrd, driver, device permissions, pinned SSH, routes, and previous boot slot. After the Clan switch, repeat the comparison with the installed slices and no per-job device override. Do not score software fallback.
