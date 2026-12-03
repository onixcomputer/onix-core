## Operator use

Start with a trusted, quiescent raw image file, not a device or an image used by a running guest. Use a fresh output directory: `qemu-img convert` can overwrite an existing destination.

```sh
source="$PWD/snapshot.raw"
if [ -f "$source" ] && out=$(mktemp -d) && opts=$(cat /etc/mac-pro-qcow2-zstd.opts); then
  /etc/mac-pro-qemu-img convert -f raw -O qcow2 -c -m 8 -o "$opts" \
    "$source" "$out/snapshot.qcow2" &&
  /etc/mac-pro-qemu-img check -f qcow2 "$out/snapshot.qcow2" &&
  /etc/mac-pro-qemu-img compare -f raw -F qcow2 "$source" "$out/snapshot.qcow2"
fi
```

The option file is the value of `-o`; `-m 8` keeps eight conversion coroutines. This is a standalone QCOW2 1.1 archive without a backing file. Use it only with a consumer that supports Zstandard QCOW2; use zlib when compatibility requires it. To read it back into a new sparse raw image, use `convert -f qcow2 -O raw -m 8`. The measurements cover cached local conversion, not network transfers, guest I/O or boot speed.

## Qualification

Make a 512 MiB system-like sparse fixture from deployed, immutable binaries and a 640 MiB data fixture mixing deterministic records, random bytes and holes. Rotate four zlib and Zstandard runs per fixture in private RAM scratch, keeping eight coroutines. Compare the stock 64 KiB zlib layout to the exact 128 KiB option file. Require 25% lower median conversion elapsed and CPU time, no more than 10% slower restore, at most 5% more allocated QCOW2 bytes, and at most 256 MiB process peak RSS. Check image structure, cluster size, codec, absence of backing files, complete raw size and SHA-256, retained sparsity and unchanged source bytes. Repeat with the installed command and preset after the Clan switch.
