## Operator use

For a large regular file, eight workers on the existing performance-core slice reached near the measured cold-file ceiling:

```bash
systemd-run --scope --slice=macproperformance.slice -- b3sum --num-threads 8 -- /path/to/file
```

Use `b3sum` directly if you do not need the operator-managed slice. The qualified worker count is for file input, not stdin. Sixteen workers can help when files are already in page cache and all performance cores are free. BLAKE3 digests are not interchangeable with SHA-256 manifests; keep the hash algorithm specified by the caller.

## Qualification

Run the exact native binary on a 2 GiB file on the Apple NVMe. Verify the upstream empty-input vector and the same fixture digest for every worker count. Use four rotated trials per arm (1, 4, 8 and 16 workers), read back the performance-core mask, and evict only the disposable file for cold trials. Require at least 90% physical input bytes per cold run. Select the lowest worker count with at least twice the cached throughput, at least 95% of single-worker cold throughput and at least 90% of the fastest cold median. Repeat for the installed command after the Clan switch, preserving boot, management and hardware policy.
