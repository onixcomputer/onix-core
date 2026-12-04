## Operator use

For a stable, readable tree with many populated top-level directories, pass one canonical absolute path other than `/`. Keep the output and `TMPDIR` outside that tree. The program writes NUL-delimited absolute paths to standard output:

```bash
root=$(realpath -e -- ./assets) && out=$(mktemp -d) &&
  taskset -c 4-11 /etc/mac-pro-parallel-find "$root" > "$out/files.nul" &&
  printf '%s\n' "$out/files.nul"
```

Consume the manifest only after a successful exit. Hidden and ignored names are included, symlinks are not followed, and directories on a different filesystem from the root are not traversed. Root-level regular files are included. Ordering is unspecified; use `sort -z` when a stable order is required. Listings are staged privately until every walker succeeds, which costs temporary space proportional to the output and some extra CPU. This is a warm-metadata optimization, not a replacement for arbitrary `find` expressions, mutable trees or a single deep branch.

## Qualification

In private RAM on Avalanche CPUs 4–11, compare the stock one-process `find -xdev -type f -print0` with one, two, four and eight sharded walkers. Use a 92,172-file build tree and a 110,604-file media tree containing hidden and ignored paths, hardlinks, symlinks, a FIFO, non-UTF-8 bytes and whitespace. Compare sorted NUL records against an independent byte manifest; time enumeration and any internal staging, not the comparison sort.

Require at least 20% lower median elapsed time than both one-process controls, worst elapsed within 5% of stock median, process CPU no more than 2.25× stock and peak individual process RSS at most 128 MiB. The exact launcher must reject a missing directory, fail with no records on an unreadable subtree, handle a readable empty tree, and preserve the filesystem boundary at a first-level mount. Repeat the exact invocation after activation.
