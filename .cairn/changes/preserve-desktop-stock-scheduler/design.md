## Context

The shared perf-tuning tag enables `scx_bpfland` with `lib.mkDefault`. britton-desktop currently runs Linux 6.18.50 with threaded interrupts and has recurring sched_ext warnings involving its Ethernet interrupt thread. The runtime SCX stop succeeded before this change.

## Decision

Override only `services.scx-loader.enable` in the desktop's machine configuration. The dependency refresh migrates the removed `services.scx` option to the loader while preserving the desktop's disabled state and the other hosts' `scx_bpfland` default. Do not mask units independently, replace schedulers, remove `threadirqs`, or combine unrelated DHCP and monitoring changes with this isolation step.

## Verification

Evaluate SCX selection for britton-desktop and aspen3. Run the Cairn proposal, design, and tasks gates and repository validation. Run the requested Clan update, compare the activated system with the deployment result, check that sched_ext remains disabled, and exercise router reachability, internet reachability, DNS, and HTTPS.

## Deployment prerequisites

The first Clan build failed before activation. Root-side evaluation cannot fetch the private `bounded-exec` dependency, so evaluate through the authenticated local account with `--build-host localhost`. The authenticated build exposed a missing DisplayLink source archive, an absent evdi module certificate, a pyopenjtalk-plus assertion tied to exception wording, and Tenstorrent native compilation failures. Prefetch the required archive, reuse the existing external-module certification helper for evdi, retain pyopenjtalk's TypeError/recovery coverage without matching incidental wording, and repair the diagnosed Tenstorrent source or toolchain cause. Keep package selections, runtime pins, and behavioral checks; do not start the disabled Qwen service or reboot.

The next build passed the pyopenjtalk behavioral suite (1679 passed, 16 skipped) and built the corrected SFPI and standalone UMD; CPU-only compiler and import smoke checks succeeded. Its remaining native closure still reached unrepaired tool dependencies, and GCC 16 exposed a missing integer header in ELFIO. Migrate every remaining native consumer and fix that dependency header. Calibre's speech test also exposed absent Speech Dispatcher Python bindings; repair the binding package's build-time interpreter discovery rather than disabling speech support or its test.

The cached Speech Dispatcher build log reports no usable Python interpreter even though Python 3.14 is a target build input. Its `strictDeps` build needs that interpreter in `nativeBuildInputs`; require `--enable-python` for Calibre's existing minimal speech dependency so missing bindings cannot silently recur.

Both Metal variants built after the dependency repairs. The next consumers exposed a stale inherited llama.cpp test patch and a GCC 16 `-Wrestrict` diagnostic in RWKV's error-message construction; repair those source/packaging mismatches without weakening checks. Calibre's speech test passed, but its FTS tests exceeded their indexing deadlines while both full Metal builds ran. Build that unchanged Calibre derivation with an isolated local builder before the remaining Clan deployment rather than dropping those tests or changing runtime indexing.

The isolated Calibre build passed FTS but exposed a separate shared-fixture race: without `CI=true`, `get_simple_book()` can return a cache file while another worker is still converting it. A two-process probe using the 9.16 fixture helper and the installed 9.14 conversion runtime reproduced the exact missing-OPF error. Build fixtures in a sibling temporary directory and atomically replace the cache file only after conversion completes; the same probe then kept the partial fixture private and opened the completed EPUB successfully. Keep the complete existing Calibre test selection.

The pinned llama fork also explicitly disables dynamic backend loading while inheriting nixpkgs' dynamic-backend install directory. Remove that incompatible directory flag, retaining linked backend selection and existing checks.

A host-only harness compiled the patched RWKV shape validator with GCC 16.2, `-O3 -Wall -Wextra -Werror`. It computed `{2,3}` as 6 with allocation forbidden, rejected empty/zero/overflowing shapes, and kept diagnostic reads inside a sliced `string_view`.

Both installed RWKV runtime variants passed their host-only `--self-test`. Calibre 9.16's existing suite completed with 673 passed, 53 skipped, and no failures or errors. Runtime smoke additionally exposed that its Python build environment found Speech Dispatcher bindings but its installed interpreter did not; preserve the selected minimal binding dependency in the existing Qt wrappers' `PYTHONPATH`. The installed binding and Calibre speech backend class then loaded successfully. The deliberately minimal dependency does not include a speech daemon, so this is not an end-to-end audio claim.

llama.cpp compiled all targets, then its existing suite exposed two more prerequisites: backend registration eagerly required the Metalium runtime even for CPU-only tests, and the model fixture downloaded from the network inside the sandbox. Supply the existing test model through a checksum-pinned Nix fetch without excluding tests; the unmodified CMake fixture script accepted the seeded model with network proxies pointing at a closed local port. Repair backend lifecycle separately so enumeration is device-free and real Metalium use retains its initialization errors. A hardware-only check may explicitly report unavailable devices as a CTest skip, never as a fabricated pass.

The repaired llama package completed its existing 52-test CTest selection: 51 passed, and the hardware test explicitly skipped because the builder has no visible Tenstorrent device. A local loopback `llama-server` smoke with `TT_VISIBLE_DEVICES=''` and no runtime-root environment returned healthy status and generated eight CPU tokens through `/completion`; syscall tracing showed no `/dev/tenstorrent` opens. The smoke server and temporary probes were stopped/removed. These checks do not establish hardware inference correctness.

## Deployment result

`clan m u britton-desktop --build-host localhost`, with Nix automatic-GC thresholds temporarily set to zero for the command, built the remaining closure and reported success after retrying activation. `/run/current-system` and the system profile both resolve to `/nix/store/30fmvq4jmiaksrnv7rj5lhbxi62r17w9-nixos-system-britton-desktop-26.11.20261020.5adc508`. Clan accepted that matching generation despite activation errors; this was not a clean activation.

The activation scripts could not lower `datapool/kache-nix` below its used or reserved space, and changing `/var/cache/kache-nix` permissions failed with `Disk quota exceeded`. Home Manager remained failed because existing `~/.config/systemd/user/meshtop.service` and `~/.omp/agent/extensions/research-tools` would be clobbered. No conflicting files or cache data were deleted to bypass these errors.

The post-switch service inspection found RustFS, Radicle, Radicle replication, and Kache bucket provisioning successful again after their initial activation failures. `celld-site`, `celld`, `collie-serve`, and `kache-rustfs` were still auto-restarting. `llamacpp-server-supra-router` had restarted 12 times and was in its pre-start phase. Home Manager and the Collie front door had already been failing before this deployment; the inspection does not establish the origin of every other service failure.

The running kernel remains 6.18.50; no reboot was performed. `/sys/kernel/sched_ext/state` reports `disabled`, and `scx.service` is absent/inactive. Router `192.168.1.1` and public address `1.1.1.1` each answered all five probes with zero packet loss. A fresh `resolvectl query github.com` resolved through `enp13s0`, and direct, no-proxy HTTPS to GitHub returned HTTP 200. The existing duplicate DHCP default routes remain unchanged as required by the isolation scope. These short checks verify current connectivity, not stability over the reported multi-hour failure window.

## Risks

Stock scheduling changes workload latency relative to bpfland. The kernel warnings identify a diagnostic lead, not a proven outage cause. A live switch does not replace the running kernel, and short connectivity checks cannot establish stability over the reported multi-hour failure window.
