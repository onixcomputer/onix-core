# Tasks

## 1. Implement the benchmark

- [x] [serial] Install `mac-pro-bench` with fixture creation, three timed measurements, and the JSON record. r[onix.britton-mac-pro.generation-bench]
  - `generationBench` is installed through `environment.systemPackages`; `nixfmt --check` and Cairn validate pass. The first build exposed that an edit had dropped the storage-health jq query; the query was restored, verified byte-for-byte against the previous commit, and the generation rebuilt.

## 2. Deploy and record a baseline

- [x] [serial] Deploy the generation through Clan and run the bench on the installed command. r[onix.britton-mac-pro.generation-bench]
  - Generation 183 activated; `mac-pro-bench` created 516 MiB of fixtures under `/var/lib/mac-pro-bench/fixtures` and wrote `results/20261205T215759Z.json` for kernel 7.3.7: VP9 VA-API 342 ms, H.264 software 119 ms, SHA-256 of 512 MiB 248 ms, all return code 0.

## 3. Lengthen the fixtures for a stable gate

- [ ] [serial] Replace the 90-frame fixtures with 300-frame inputs and recheck the spread. r[onix.britton-mac-pro.generation-bench]
- [ ] [serial] Take the minimum of three decode runs and confirm the spread tightens. r[onix.britton-mac-pro.generation-bench]
- [ ] [serial] Pin the software decode to the second Avalanche bank with four threads and confirm the spread. r[onix.britton-mac-pro.generation-bench]
