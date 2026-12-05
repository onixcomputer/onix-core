## Why

The Mac Pro's recorded media and storage qualifications used fixtures and harness scripts that were staged outside the generation and are gone. A later Asahi bump could not replay its suite on the live host, and every future automatic generation carries the same blind spot: its performance and decode behavior are unmeasured unless someone rebuilds the fixtures by hand.

## What changes

Install a root-only `mac-pro-bench` command on the Mac Pro. It creates deterministic fixtures once under `/var/lib/mac-pro-bench/fixtures` (H.264 main 1080p, VP9 1080p, a 512 MiB ballast file), measures a VP9 VA-API decode, an H.264 software decode, and a parallel SHA-256 of the ballast, then writes a JSON record under `/var/lib/mac-pro-bench/results` that names the active generation and kernel. It runs only when invoked; no timer, boot hook, or existing tuning changes.
