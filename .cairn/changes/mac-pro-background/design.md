## Operator use

```bash
/etc/mac-pro-background tar -xf big.tar.gz
/etc/mac-pro-background nice make -j2
````

The runner pins the whole process tree to efficiency CPUs 0–3 and 12–15, clears the utilization clamp minimum, and runs at nice 10. It passes the command's exit status through; with no arguments it exits 64. It is not a sandbox, does not throttle disk or network I/O, and will be slower than unpinned work — that cost buys foreground isolation. Do not use it for latency-sensitive commands.

In the qualified experiment a banked x264 render took 0.596 s alone, 0.655 s beside an unpinned 4K encode (+9.9%) and 0.599 s beside the same encode under the runner (+0.6%). The background encode itself slowed from 0.610 s unpinned to 1.189 s on the efficiency cluster, which is the intended trade.

## Qualification

Use a 240-frame 1080p60 source rendered by the installed banked x264 launcher as the foreground, and a 48-frame 4K30 encode as background work. Measure the foreground alone, beside an unpinned background encode, and beside the same encode under the runner, with six rotated repetitions each. Require the runner case to stay within 3% of solo foreground time, the unpinned case to exceed solo by at least 6%, and the background job under the runner to stay within 15% of its own solo time. Check argument forwarding, exit status propagation, the efficiency affinity mask, and that no arguments exits 64. Repeat with the exact staged and installed launcher and preserve the previous EFI slot through the gated Clan switch.
