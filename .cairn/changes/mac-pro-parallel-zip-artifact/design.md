## Operator use

Run in the artifact's directory with a trusted, quiescent regular file. The producer writes one standard Deflate member named after the input file; it does not archive a tree or a batch of separate files. Read one argument per line and clear inherited pigz options:

```bash
source='build artifact.tar'
if [[ -f $source ]] && mapfile -t zip_opts < /etc/mac-pro-zip-artifact.opts && out=$(mktemp -d); then
  env -u GZIP -u PIGZ mac-pro-pigz-fast "${zip_opts[@]}" -- "$source" > "$out/artifact.zip"
fi
```

The destination is in a new directory; trust the output only when the command succeeds and your ZIP reader verifies it. No source is replaced or removed. Use a regular archiver when you need multiple members, directories, or file metadata beyond the named file's bytes.

## Qualification

Compare four rotated pairs on a generated 106 MiB tar with build logs and a 128 MiB mixed binary. In private RAM scratch, compare against Info-ZIP `-6` and the same native writer with one worker. Require at least 25% less median packing time than both, no more than 20% more CPU than Info-ZIP, at most 5% extra archive bytes, and under 256 MiB peak process RSS. Open every output with an independent ZIP reader, check that the sole member has the expected name, method and size, and verify CRC and full SHA-256. Verify unchanged input digests and repeat after the Clan switch using the installed option file.
