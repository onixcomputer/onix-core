## Operator use

Use a trusted, local ZIP with independent regular-file members at distinct paths. In a shell, set the absolute path to the archive and restore into a private new directory:

```sh
source="$PWD/build bundle.zip"
if [ -f "$source" ] && out=$(mktemp -d); then
  RAYON_NUM_THREADS=4 taskset -c 4-11 /etc/mac-pro-ripunzip \
    -q unzip-file -d "$out" -- "$source" && printf '%s\n' "$out"
fi
```

Use the directory only on success. A failure may leave partial files. The CPU mask applies to this process tree; it does not reserve the bank. This path restores contents, not timestamps or exact filesystem metadata. Use the standard archiver when those matter. Workers parallelize across ZIP members, not within a single compressed member; no speedup is claimed for single-file ZIPs, network paths, or disk-bound extraction.

## Qualification

Generate a 12-log bundle and a 20-library bundle from deterministic logs and the pinned FFmpeg libraries, and write standard Deflate ZIPs with the locked 7-Zip. On the same 4–11 CPU mask, rotate four extractions per fixture with Info-ZIP, 7-Zip, and RIPUnzip at one, two and four Rayon workers. Require at least 65% lower median wall time than the faster standard extractor, at least 60% lower than one RIPUnzip worker, and at least 25% lower than two. Require no more than 15% more median process CPU than one worker and no more than 32 MiB process peak RSS. Check the complete name/type and SHA-256 manifests, an executable's mode, unchanged archives and rejection of a truncated ZIP. Restore to fresh private tmpfs directories, not the SSD. Repeat with the projected executable and after the Clan switch.
