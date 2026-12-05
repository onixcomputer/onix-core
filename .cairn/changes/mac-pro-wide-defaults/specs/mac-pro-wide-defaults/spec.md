## MODIFIED Requirements

### Requirement: Ordered JSON reporting

r[onix.britton-mac-pro.json-batch] The Mac Pro MUST expose an opt-in reporter that runs one jq program over many JSON documents in contiguous lanes on both performance clusters by default (sixteen lanes), with the first or second bank available through `--bank 0|1` and `--lanes 1..8`. It MUST produce byte-identical ordered output for any accepted lane count and bank, refuse unknown flags, invalid lane counts, a missing program or unreadable inputs, and leave stock `jq` unchanged.

### Requirement: Explicit-file literal search

r[onix.britton-mac-pro.bulk-grep] The Mac Pro MUST expose an explicit-file literal search that runs ripgrep with sixteen threads across both performance clusters by default, with three-thread banked modes through `--bank 0|1`. It MUST emit the same NUL-separated matched-path set for the same literal and files, refuse unusable operands, and leave stock tools unchanged.

### Requirement: Low-memory NUL manifest sorting

r[onix.britton-mac-pro.manifest-sort] The Mac Pro MUST expose a sort preset that sorts NUL-separated manifests with a 128 MiB buffer inside a 1024 uclamp floor, on both performance clusters with four parallel lanes by default, or on CPUs 4-11 with two lanes through `--bank 0`. It MUST keep the sort arguments and output bytes unchanged and MUST NOT exceed the qualified memory bound.
