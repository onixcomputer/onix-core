## Operator use

```bash
(set -o noclobber; mac-pro-sha256sum -- weights/*.safetensors > SHA256SUMS)
sha256sum --check --strict SHA256SUMS
```

Run both commands from the same directory. The unprivileged launcher takes one or more file paths, with optional `--`. It preserves argument order, repeated paths and GNU filename escaping. It does not read a `-` argument from stdin; spell a local file of that name `./-`. A hashing failure returns nonzero and emits no manifest lines. The calling shell may still create the destination; use the exit status before publishing it.

Up to four independent files are hashed at once. Four was the smallest budget that met the 2.5× speed gate for both layouts. The reported gain is for RAM-resident files, not a guarantee for cold storage, small batches, or one file. Stock `sha256sum` and `b3sum` are unchanged.

## Qualification

Use four rotated trials per arm on eight equal 256 MiB files and nine files of 64–512 MiB in private RAM scratch. Compare two, four and eight workers with the exact stock serial command. Require at least 2.5× speedup in both layouts, at most 25% greater aggregate CPU time, and byte-for-byte stock manifest output. Verify stock `--check --strict`, unusual filenames, argument order, duplicate paths and fail-closed output for absent or unreadable inputs. Stage the exact Mac-only generation and repeat with the installed command after the gated Clan switch, preserving boot and management paths.
