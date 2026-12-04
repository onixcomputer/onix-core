## Operator use

Use this for trusted, related regular files up to 32 MiB when the recipient already has the exact base. Keep the base and target unchanged during packing. In Bash, create the delta and checksum records in a fresh directory:

```bash
(
  set -euo pipefail
  base="$PWD/base.tar"
  target="$PWD/target.tar"
  for file in "$base" "$target"; do
    [[ -f $file ]] && (( $(stat -Lc %s -- "$file") <= 32 * 1024 * 1024 )) || exit 1
  done
  mapfile -t opts < /etc/mac-pro-zstd-delta-pack.opts
  work=$(mktemp -d)
  sha256sum < "$base" > "$work/base.sha256"
  sha256sum < "$target" > "$work/target.sha256"
  /run/current-system/sw/bin/zstd "${opts[@]}" "--patch-from=$base" \
    -- "$target" > "$work/target.delta.zst"
  printf '%s\n' "$work"
)
```

On restore, verify the exact base and recovered target against the trusted producer's two checksum records. Set `bundle` to the directory containing the delta and both records:

```bash
(
  set -euo pipefail
  base="$PWD/base.tar"
  bundle="$PWD/delta-bundle"
  [[ -f $base ]] && (( $(stat -Lc %s -- "$base") <= 32 * 1024 * 1024 )) || exit 1
  sha256sum --check --strict -- "$bundle/base.sha256" < "$base"
  mapfile -t opts < /etc/mac-pro-zstd-delta-restore.opts
  work=$(mktemp -d)
  /run/current-system/sw/bin/zstd "${opts[@]}" "--patch-from=$base" \
    -- "$bundle/target.delta.zst" > "$work/target.tar"
  sha256sum --check --strict -- "$bundle/target.sha256" < "$work/target.tar"
  printf '%s\n' "$work/target.tar"
)
```

Publish only after success. A failed decode may have written partial bytes in the private directory. The frame checksum detects corruption; the separate SHA-256 checks establish the base and target identities. The 96 MiB Zstandard memory setting is not a process RSS limit. If the base isn't already available or must be discarded, keep a full archive instead.

## Qualification

Create deterministic USTAR bundles of seven locked native FFmpeg libraries. Compare 8.1.3 headless → 9.0.2 headless and 9.0.2 headless → the live Asahi build. Rotate level-3 full archives and candidate deltas on one performance-core bank in private RAM. Time packing and restoration excluding separate SHA-256 verification. Require deltas at most 65% of the full archive, pack median within 2.5× and 100 ms of full compression, and restore median within 1.5×. Worst pack and restore must be within 3× and 2× of their control medians, respectively, and peak process RSS must be at most 192 MiB. Compare every recovered byte and require rejection of a wrong base and a truncated delta. Repeat with the exact built presets and after the switch.
