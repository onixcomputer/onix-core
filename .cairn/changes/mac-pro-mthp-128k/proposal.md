## Why

On the Mac Pro's 16 KiB kernel, dense advised anonymous mappings smaller than 32 MiB fall back to base pages. Allowing 128 KiB folios for those hints reduced minor faults eightfold and cut first-touch time. Larger 2 MiB folios saved slightly more time but used 128 times as much resident memory in the sparse control.

## What changes

The opt-in unit reduced first-touch latency but did not consistently meet the live gate for first touch plus eight warm passes. Withdraw the candidate from `britton-mac-pro` and restore the exact generation 53 closure through Clan. Retain the measurements without changing other page-size or tmpfs policies.
