# Tasks

## 1. Implement the benchmark

- [x] [serial] Install `mac-pro-bench` with fixture creation, three timed measurements, and the JSON record. r[onix.britton-mac-pro.generation-bench]
  - `generationBench` is installed through `environment.systemPackages`; `nixfmt --check` and Cairn validate pass. The first build exposed that an edit had dropped the storage-health jq query; the query was restored, verified byte-for-byte against the previous commit, and the generation rebuilt.

## 2. Deploy and record a baseline

- [x] [serial] Deploy the generation through Clan and run the bench on the installed command. r[onix.britton-mac-pro.generation-bench]
  - Generation 183 activated; `mac-pro-bench` created 516 MiB of fixtures under `/var/lib/mac-pro-bench/fixtures` and wrote `results/20261205T215759Z.json` for kernel 7.3.7: VP9 VA-API 342 ms, H.264 software 119 ms, SHA-256 of 512 MiB 248 ms, all return code 0.

## 3. Lengthen the fixtures for a stable gate

- [x] [serial] Replace the 90-frame fixtures with 300-frame inputs and recheck the spread. r[onix.britton-mac-pro.generation-bench]
  - Generation 184 created `…-300` fixtures. VP9 VA-API tightened to 975–989 ms (±1.4%), but software H.264 still spread 285–369 ms because a single decode is dominated by startup and frequency ramp.

## 4. Take the minimum of three decode runs

- [x] [serial] Take the minimum of three decode runs and confirm the spread tightens. r[onix.britton-mac-pro.generation-bench]
  - Generation 185 ran each decode three times and kept the minimum; H.264 remained correlated at 250–321 ms, so the decode was also pinned.

- [x] [serial] Pin the software decode to the second Avalanche bank with four threads and confirm the spread. r[onix.britton-mac-pro.generation-bench]
  - Generation 186 pins `taskset` to `16-23` with `-threads 4`. Three consecutive records: VP9 961/972/973 ms, H.264 322/332/333 ms (±1.7%), SHA-256 242/242/242 ms — the record is now a usable regression gate.

## 5. Measure switches automatically

- [x] [serial] Trigger the bench from a path unit on the system profile and confirm a record after a switch. r[onix.britton-mac-pro.generation-bench]
  - Generation 187 installs `mac-pro-bench-switch.path`, active and waiting, with a 60 s settle delay. Starting the paired service directly reported `Result=success` and wrote `results/20261205T221825Z.json`; the path trigger itself will be observed on the next generation switch.

- [x] [serial] Watch the profiles directory after the symlink-only path unit missed a switch, and confirm a record. r[onix.britton-mac-pro.generation-bench]
  - Generation 188 switched with the symlink-only unit and produced no record; `/nix/var/nix/profiles` is now watched in addition to `system`.
  - A probe entry in `/nix/var/nix/profiles` fired the service (22:34:04 UTC) and wrote `results/20261205T223409Z.json` for `system-189-link` / kernel 7.3.7: VP9 977 ms, H.264 326 ms, SHA-256 242 ms — in line with the manual records.

- [x] [serial] Name the fixture set in each record and print deltas against the previous same-fixture record. r[onix.britton-mac-pro.generation-bench]
  - Generation 190 wrote records with fixtures and printed `vp9_vaapi: 977 ms vs 979 ms (-0.204%)`, `h264_software: 333 ms vs 321 ms (3.738%)`, `sha256_512mib: 240 ms vs 240 ms (0%)`. The scan was alphabetical and compared against the oldest matching record, so generation 191 scans newest-first.
  - Generation 191 scans newest-first. Two consecutive runs printed `vp9_vaapi: 974 ms vs 973 ms (0.103%)`, `h264_software: 325 ms vs 328 ms (-0.915%)`, `sha256_512mib: 240 ms vs 242 ms (-0.826%)`, then `974 vs 974 (0%)`, `334 vs 325 (2.769%)`, `240 vs 240 (0%)`.

- [x] [serial] Add the 20% regression gate to the switch-triggered run and verify the installed service. r[onix.britton-mac-pro.generation-bench]
  - Generation 193's service runs `mac-pro-bench --gate 20`; a normal run printed `vp9_vaapi: 977 ms vs 965 ms (1.244%)` and exited 0, while a doctored 5000 ms record produced `regression above 20%` and exit 1. The gate edit first dropped `jq -n` (slurpfile-only programs need null input), which the pass/fail check caught before the service was trusted.

- [x] [serial] Exercise the gate end to end and document whether it blocks deployments. r[onix.britton-mac-pro.generation-bench]
  - With a planted 5000 ms record, the generation-194 switch warned `the following units failed: mac-pro-bench-switch.service (Result: exit-code)`, but `onix-deploy` still reported `OK no new failed systemd units` and exited 0. The gate is therefore a signal, not a deploy blocker; the settle was returned to 60 s so measurements run after the activation finishes.
