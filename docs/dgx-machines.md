# DGX machine lifecycle

Already-running native Sparks use the ordinary Nickel/Clan fleet. The separate experimental Devenv interface remains a device-free installation path.

## Native Spark hosts

`spark-e442`, `spark-6d1b`, and `spark-a0a0` are concrete `aarch64-linux` hosts in
`inventory/core/machines.ncl`. Their `kindling-spark` tag imports the pinned
`spark-nixos` hardware and Kindling modules. Each `machines/<name>/configuration.nix`
owns its root UUID, LAN/fabric addresses, routes, and mentat identity. onix-core owns
machine policy and deployment. spark-nixos owns the reusable host modules.

These are existing native NixOS roots alongside DGX OS, not Devenv installation
targets. The native tag retains the signed Canonical `6.17.0-1029-nvidia` kernel,
NVIDIA `580.173.02`, the validated Docker package, the 16 GiB native swapfile,
model/cache binds, and `hardware.dgx-spark.gpuClockCap = 2200`. The hardware module's
single `gpu-clock-cap.service` owns that ceiling. Do not enable the separate legacy
`dgx-spark-power` service or select a kernel/driver upgrade as part of deployment.

The systemd initrd runs `spark-nixos-root.service` after `sysroot.mount` and before
root-fs admission and fstab parsing. It rejects a missing `.spark-nixos-root`
marker before changing mounts, selects the independent NixOS directory, retains
DGX OS at `/mnt/dgx-os`, and binds the original `/nix` and `/home` into the new
root. This replaces the retired scripted-initrd hook; it does not alter GRUB
selection, confirmation markers, or the trial-revert policy.

Unit changes reload the existing clock-cap command instead of running its reset
and start sequence. Docker, mentatd, the console, networkd, NVIDIA persistence,
and the NVIDIA CDI generator do not restart automatically for a source-only
switch. Docker requires the CDI generator, so stopping that generator also stops
Docker and its model containers. Refresh it only during deliberate model
maintenance. Driver or critical-daemon binary changes need a deliberate
maintenance action, not an incidental restart.

Evaluate and build on the workstation with this repository's Wasm-enabled Nix.
The hosts deliberately retain stock Nix 2.35, which cannot evaluate the Nickel
inventory. Their declared `deploy.buildHost = "localhost"` keeps evaluation local.
The following builds need a working aarch64 builder or workstation binfmt support.
`--builders ""` selects the workstation instead of its remote build farm:

```console
nix build --builders "" --no-link --print-out-paths \
  .#nixosConfigurations.spark-e442.config.system.build.toplevel \
  .#nixosConfigurations.spark-6d1b.config.system.build.toplevel \
  .#nixosConfigurations.spark-a0a0.config.system.build.toplevel
nix build --builders "" --no-link \
  .#checks.x86_64-linux.spark-native-root-admission \
  .#checks.x86_64-linux.tag-registry-sync
clan vars check spark-e442 --flake .
clan vars check spark-6d1b --flake .
clan vars check spark-a0a0 --flake .
```

The existing SSH host identities were adopted into Clan's encrypted vars rather
than rotated. Preserve them. `brittonr` keeps uid/gid 1000, its existing authorized
key, and passwordless sudo. Root SSH remains disabled. The mentat key stays at
`/etc/spark/mentat.key`, outside the repository and Nix store.

Before switching, copy each built closure to its declared non-root SSH target and
run its `bin/switch-to-configuration dry-activate` through `sudo -n`. For example:
Upload Clan's key material before a first preview so its dry activation can read
the SOPS key. Check the full output, not just the exit status, for failed snippets:

```console
clan vars upload spark-e442 --flake .
clan vars upload spark-6d1b --flake .
clan vars upload spark-a0a0 --flake .
```


```sh
system=$(nix build --builders "" --no-link --print-out-paths \
  .#nixosConfigurations.spark-e442.config.system.build.toplevel)
nix copy --to ssh-ng://brittonr@192.168.1.244 --no-check-sigs "$system"
ssh brittonr@192.168.1.244 sudo -n "$system/bin/switch-to-configuration" dry-activate
```

The copy uses Clan's authenticated administrative import path into a trusted
remote store. `--no-check-sigs` matches Clan's own closure transfer. It does not
disable the target daemon's normal signature policy. Keep strict SSH host-key
verification and the existing non-root/sudo authority boundary.

Review the preview for all three hosts. Reject any stop/restart of Docker, the
model containers, mentatd, or the status console. Review fabric and mount changes
before acting. A preview is not permission to bypass a switch inhibitor.

Inspect Docker's `Requires=` dependencies too, not just Docker's own preview
line. An earlier cutover reported that Docker would not restart but stopped its
required CDI generator, which stopped all three model containers. The native tag
now preserves that generator. Manual restarts and device-triggered refreshes are
not covered by the configuration-switch policy.

Deploy explicit machine names through the supported Clan path:

```sh
CLAN_NO_COMMIT=1 NIX_CONFIG='min-free = 0
max-free = 0' clan machines update spark-e442 spark-6d1b spark-a0a0 \
  --flake . --host-key-check strict --option builders ""
```

The explicit-update guard excludes these hosts from an unqualified fleet update.
The GC override prevents local generator paths from disappearing mid-deploy.
Clan uploads its vars and activates over the declared `brittonr`/sudo boundary.
Deployment must not reboot a box or restart the live three-rank DeepSeek group.

Afterwards, compare `/run/current-system` with the selected realized systems and
check boot IDs, protected service/model PIDs and start times, swap, fabric peers,
and a real DeepSeek completion. Sample all three GPUs during inference and verify
SM clocks stay at or below 2200 MHz. Container state or a model listing alone is
not serving evidence.

Clan builds an archived flake without a Git revision. Its realized system path
can differ from the working-tree build. Compare the running generation with the
exact system path selected in Clan's deployment output.

The external GRUB hook checks the declared filesystem UUID and refreshes only
the managed NixOS entries. It never changes the saved default or writes EFI
variables. Keep `/run/nixos-confirmed` and DGX OS recovery intact. If a preview
fails, do not reboot or stop models to make the cutover pass. Retain the previous
realized generation for rollback through the same non-root/sudo boundary.

The native cutover's bounded observations live in
`.cairn/changes/integrate-native-spark-fleet/evidence/`. They cover only the named
hosts and recorded run, not a new-kernel boot, generic GB10 correctness, firmware,
or sustained thermal stability. The workstation-private flakes are historical
recovery inputs, not the source for routine management.

The first recorded activation interrupted DeepSeek through the CDI dependency.
The same existing containers were restored, workers before head. The corrected
Clan deployment preserved every protected service and model process while 109
real API requests returned `42`. A subsequent completion correctly generated
integers 1 through 64. Across 246 clock samples per host, peak SM clocks were
2177 MHz (`spark-e442`), 2190 MHz (`spark-6d1b`), and 2197 MHz (`spark-a0a0`).
The failed run remains in the evidence. It is not zero-downtime acceptance.

### Default boot and recovery

All three native Sparks default to the normal `spark-nixos` GRUB entry after the
owner-authorized promotion. DGX OS remains installed with its recovery entry.
The persistent operator-owned file on the DGX OS filesystem is
`/etc/default/grub.d/zz-spark-nixos-default.cfg`:

```sh
# Persistent native Spark boot selection. Managed by onix-core operators.
GRUB_DEFAULT=spark-nixos
```

Use the stable entry ID, not a menu index or `spark-nixos-trial`. The native boot
hook refreshes that entry to the deployed generation and leaves this choice
alone. Ordinary Clan deployments do not promote a host or alter `grubenv`.

After an approved default-policy change, regenerate GRUB through the existing
UUID-checked native hook, inside a private mount namespace. Resolve its path on
the workstation, from this repository, and use the matching host and SSH target:

```sh
hook=$(nix eval --raw .#nixosConfigurations.spark-e442.config.boot.loader.external.installHook)
ssh brittonr@192.168.1.244 sudo -n unshare --mount --propagation private \
  "$hook" --update-grub /mnt/dgx-os
ssh brittonr@192.168.1.244 sudo -n chroot /mnt/dgx-os \
  /usr/bin/env PATH=/usr/sbin:/usr/bin:/sbin:/bin \
  grub-script-check /boot/grub/grub.cfg
ssh brittonr@192.168.1.244 sudo -n chroot /mnt/dgx-os \
  /usr/bin/env PATH=/usr/sbin:/usr/bin:/sbin:/bin \
  grub-editenv /boot/grub/grubenv list
```

Verify that the generated configuration selects `spark-nixos`, its normal entry
names the deployed generation without `nixos.trial`, and `next_entry` is empty.
To restore the original DGX OS default, remove only the operator-owned drop-in
and regenerate GRUB with the same hook. Do not edit `grub.cfg` or `grubenv` by
hand, write EFI variables, or reboot without separate authorization.

Promotion changed no running generation, boot ID, protected service, or model
process. A real DeepSeek completion remained correct. The `nixos-default-*.json`
receipts in the evidence directory above retain the before/after boot and runtime
facts. No reboot was performed, so the newly selected boot path has not been
boot-tested. The existing hidden, zero-second menu policy is unchanged. This
promotion does not add automatic boot-failure fallback to DGX OS.

### Isolated optimization experiments

`scripts/spark-optimization/` prepares experiments. Nothing imports it into a
machine, inventory, flake, model launcher or service. Planning is offline. It
does not deploy, restart a process, change clocks, flush caches or write boot
state. The onix-core operators own this package for the existing TP3 service.

`profiles.ncl` and `workloads.ncl` are the human-authored inputs. The generated
`runtime-baseline.json` records filtered read-only inspection of the running
containers, including their IDs, image IDs and BLAKE3 source/config identities.
The inspected baseline is TP3, GMU 0.78, context 1,048,576, 32 sequences, a 4096
token scheduling budget and DSpark K=3. Draft sampling stays probabilistic,
rejection sampling stays block, adaptive verification stays off, and graphs
stay `FULL_AND_PIECEWISE`. Native RDMA, parser choices, weights, kernel and
driver are outside these candidate overrides.

Each candidate starts from that baseline, not from another candidate:

| Profile | Independent change | Tradeoff |
|---|---|---|
| `baseline` | None | Control, not proof that an endpoint matches the receipt |
| `batch-2048`, `batch-8192` | Scheduling budget 4096 → 2048 or 8192 | Measure latency and throughput rather than assuming a benefit |
| `draft-1`, `draft-2` | DSpark K=3 → 1 or 2 | Graph sizes change with K. No GPU launch or speedup verified |
| `context-128k`, `context-256k` | Total context → 131072 or 262144 | Explicit capability reduction. Longer requests no longer fit |
| `sequences-4`, `sequences-8` | Scheduler sequence capacity 32 → 4 or 8 | Explicit capacity reduction. Requests may wait longer |
| `clock-2000` | Requested GPU ceiling 2200 → 2000 MHz | Plan only. No vLLM override or group restart is required by this axis |

The pinned runtime is `0.28.1rc1.dev388+g8a728663c`. Its inspected DeepSeek
validators admit K=1/2/3 against trained block size 5. Draft and target query
shapes require the sorted union of `K*n` and `(K+1)*n` for
`n=1..max_num_seqs`. Plans include those dependent graph changes. The head and
one worker have a different image ID from the other worker. Listed effective
source/config identities agree, but this is not whole-image equivalence.

`probe_runtime.py --ssh-host USER@HOST --rank HOSTNAME` separately attempts the
real installed config classes with CUDA hidden and initialization guarded.
Its strict read-only policy permits only verified `/dev/null` discard writes
and `/sbin/ldconfig -p` among import-time side effects. A Torch temporary-file
write prevents config instantiation on the inspected runtime. This is an
unavailable CPU validation result, not a pass. The guard is not a security
sandbox. Source inspection does not prove GPU startup, graph capture, model
correctness or performance.

From the repository root, open an operator shell and review a plan:

```sh
nix shell --inputs-from . nixpkgs#nickel nixpkgs#b3sum
python3 scripts/spark-optimization/bench.py plan \
  --profile draft-1 --workload arithmetic --concurrency 1 \
  --cache-case cold --repetitions 1
```

No arguments also selects offline planning. `--policy` and `--workloads` accept
Nickel or already-exported JSON. The `changes` and `vllm_arg_overrides` records
are review data, not executable launch commands. Profiles remain unverified
operator labels even when a benchmark runs.

#### Future benchmark execution requires separate authorization

The preparation exercise issued no production inference requests. After an
operator authorizes load, create an authenticated tunnel to the head in one
terminal:

```sh
ssh -N -T -o ExitOnForwardFailure=yes \
  -L 127.0.0.1:18888:127.0.0.1:8888 brittonr@192.168.1.244
```

Then, from the operator shell, select a small explicit workload:

```sh
python3 scripts/spark-optimization/bench.py run --execute \
  --endpoint http://127.0.0.1:18888 --model deepseek-v4.1-flash \
  --profile baseline --workload arithmetic --workload code --workload tool \
  --concurrency 1 --cache-case cold --cache-case warm --repetitions 3 \
  --tokenize --timeout 120 --output /var/tmp/spark-baseline-short.json \
  --agent spark-e442=http://192.168.1.244:8090/mcp \
  --agent spark-a0a0=http://192.168.1.234:8090/mcp \
  --agent spark-6d1b=http://192.168.1.233:8090/mcp
python3 scripts/spark-optimization/bench.py report \
  /var/tmp/spark-baseline-short.json
```

Use `--api-key-env NAME` if authentication is needed. Keys come only from the
environment and are redacted from saved output. Endpoints must be explicit
numeric loopback HTTP addresses. There is no production default, proxy,
redirect following or retry. Output files are created exclusively.

Repeat `--workload`, `--concurrency` and `--cache-case` to select the matrix.
Retrieval IDs are `retrieval-2k`, `retrieval-32k` and `retrieval-128k`.
Concurrency choices are 1, 2 and 4. Sized retrieval requires `--tokenize`,
allows at most five calibration queries per case and checks final usage within
5% of the target. The context limit includes output tokens, so a 131072-token
prompt is not automatically valid for `context-128k`. Plans print request,
requested-output-token and prompt-byte bounds before inference. Warm-up counts
against admission, not throughput. Hard limits are 384 inference requests,
131072 requested output tokens, 128 MiB aggregate prompts, 2 MiB per prompt and
8 MiB per response. The per-request inference deadline is absolute.

Warm cases reuse an excluded warm-up's exact prompt. Cold cases use unique
early prefixes, not a global cache flush. Cache intent is not proof of a cache
hit. Before/after engine counters may include other traffic. Resource snapshots
are outside measured intervals and retain GPU, host-memory and raw RDMA facts.
Missing diagnostics stay unavailable and do not invent zero-valued samples.

Reports include exact-answer/tool-call correctness, measured prompt/output
usage, p50/p95 client first-output-chunk latency, stream gaps and token-count-
derived average TPOT. Chunk arrival is not an individual token timestamp.
Throughput is completed output tokens over the sum of non-overlapping measured
case intervals, never the sum of request rates. Incomplete streams, missing
final usage, output truncation and out-of-size trials are failures. Reject a
comparison with failed correctness even if transport measurements completed.

#### Future 2000 versus 2200 MHz comparison

Use identical workloads, request bounds and concurrency at both settings,
preferably interleaved 2200/2000/2200 after thermal stabilization. Control other
traffic or record it as a confounder. Selecting `clock-2000` does not change a
clock. With separate authority, request `nvidia-smi --lock-gpu-clocks=0,2000` on
each rank, then record requested and observed clocks separately. Restore the
existing 2200 MHz policy on every rank with
`sudo systemctl reload gpu-clock-cap.service`. Do not use a clock reset to
restore this baseline, or restart Docker, the NVIDIA driver or mentatd.

Record external total wall power for all three nodes, synchronized to UTC.
Supply CSV columns `timestamp_utc,watts` with strictly increasing UTC samples
covering every measured interval, including both boundaries:

```sh
python3 scripts/spark-optimization/bench.py report \
  /var/tmp/spark-clock-2000-run.json \
  --wall-power-csv /var/tmp/spark-total-wall.csv \
  --output /var/tmp/spark-clock-2000-report.json
```

Integration uses clipped piecewise-linear trapezoids without extrapolation.
Warm-up, tokenizer and diagnostic intervals are excluded. Joules/output-token
requires complete valid output counts. Without a valid external trace, wall
energy is unavailable. NVIDIA's GPU watts are never substituted. No measured
energy saving or performance improvement is claimed by this preparation.

#### Model candidate activation and recovery

Any launch-changing profile needs a separately approved whole-TP3 maintenance
window. Retain all three original containers, their immutable launch settings,
per-rank native RDMA environment, bind sources and weights. Do not remove or
overwrite them. Use separate candidate names and writable caches, and apply
only the reviewed overrides to the freshly captured original configuration.
The historical `deepseek-spark-1017` rollout is not a candidate launcher: it
removes containers and its transport defaults differ from the running cluster.

To recover after an authorized trial, stop the candidate group, restore any
experiment-owned clock changes, and start the retained originals worker-first:
`spark-6d1b`, then `spark-a0a0`, then head `spark-e442`. Resolve their original
container IDs from `runtime-baseline.json`. `docker start` retains their
original command/environment/mount configuration. Recheck those identities,
health and clocks, then run authorized correctness checks. The benchmark has
no automatic cutover or recovery authority.

Preparation evidence is under
`.cairn/changes/prepare-spark-optimization-experiments/evidence/`. The local
synthetic HTTP/tokenizer/wall-trace smoke proves protocol handling, not real
model tokenization, correctness, speed or energy. Real MCP reads and before/
after source, boot, generation, protected-unit and model-process identities are
recorded separately. Reproduce local regressions with
`nix shell --inputs-from . nixpkgs#b3sum nixpkgs#python3Packages.pytest -c pytest -q`.



## Experimental Devenv installation interface


The canary uses `cachix/devenv` commit `6e61f6a12f730b81228f70ee2487320fdbb1e2fc`. The normal development shell uses a separate Devenv input.

## Devenv boundary

The production Devenv DGX map is empty. That installation interface defines no machine name, target, disk, hardware report, or host key. The native Clan hosts above do not populate it.

The `dgx-machine` command has two operations:

```console
dgx-machine info
dgx-machine build <name>
```

The `info` operation reads Devenv machine metadata. The `build` operation builds `machines.<name>` without target access.

The command rejects `install`, `deploy`, unknown operations, and undeclared machine names. A separate authorized Cairn change must add live operations.

CAUTION: Do not invoke the experimental Devenv CLI directly for a DGX machine. Its install operation can erase the declared disks.

## Machine data

Nickel owns the production machine map in `inventory/dgx/machines.ncl`. The generated input is `inventory/dgx/generated/machines.json`.

Each real machine needs these reviewed facts:

- a Devenv-safe machine name
- the `aarch64-linux` system
- a root SSH target
- a stable `/dev/disk/by-id/...` disk identity
- a machine-specific Disko module
- a committed facter report
- a strict `known_hosts` file and its SHA256 fingerprint
- the `framework-only` access policy
- SecretSpec names for each required runtime credential
- one Mesh-LLM backend owner
- the model alias that Mesh-LLM requests
- an optional hash-pinned local GGUF profile

Machine files use these paths:

```text
.machines/<name>/disko.nix
.machines/<name>/facter.json
.machines/<name>/known_hosts
```

Do not use a generic NVMe path, an example value, or a shared facter report.

## Safe validation

Export the typed machine data after a Nickel change:

```console
nickel export --format json inventory/dgx/machines.ncl > inventory/dgx/generated/machines.json
nix eval --builders "" --json .#lib.machines.names > inventory/dgx/generated/clan-machine-names.json
```

Build the device-free gates:

```console
nix build --builders "" .#checks.x86_64-linux.dgx-machine-inventory --no-link -L
nix build --builders "" .#checks.x86_64-linux.dgx-devenv-interface --no-link -L
nix build --builders "" .#checks.x86_64-linux.dgx-devenv-disko --no-link -L
nix build --builders "" .#checks.x86_64-linux.dgx-machine-command --no-link -L
```

These gates use synthetic data. They do not open SSH connections or activate a target.

## Secret policy

The experimental DGX Devenv project enables SecretSpec. A future authorized installation must declare every typed `DGX_*` name in `secretspec.toml`.

Devenv resolves those names only during installation. It writes private root-owned files under `/var/lib/onix-dgx-secrets` without placing values in Nix data or store paths.

The current command wrapper does not expose installation. With an empty production map, this change does not resolve or copy a secret.

The source-built Mesh-LLM `v0.72.2` package accepts `--join-file`. systemd passes only its private credential path, so the invite token never enters process arguments.

The package pins its patched llama.cpp runtime source. Its Nix build does not clone source during a build.

## Service policy

The shared DGX NixOS module provides these services and tools:

- OpenSSH
- Tailscale with a SecretSpec bootstrap auth key
- Sendme
- iroh-ssh with SecretSpec bootstrap key files
- Mesh-LLM bound to `tailscale0`
- the `graham33/nixos-dgx-spark` NixOS module for GB10 hardware and CUDA support
- a CUDA `llama.cpp` OpenAI-compatible backend on `127.0.0.1:13305`

The upstream DGX input supplies hardware, kernel, CUDA, and NVIDIA policy. This setup does not use its playbooks for model serving.

The default local model is `RWKV7-G1i-13.3B Q6_K`. Its repository revision and Hugging Face LFS SHA-256 are fixed in `modules/dgx-machine/rwkv7-profile.nix`.

A machine can replace the default through `meshBackend.localModel` in the typed Nickel inventory. A replacement needs a model alias, repository, commit, GGUF path, SHA-256, context size, GPU layer count, and runtime flags. The Mesh-LLM alias must match the selected model alias.

The shared `modules/llamacpp-server/mk-nixos-config.nix` core serves both the DGX backend and existing llama.cpp services. Other existing model instances remain available.

Mesh-LLM needs one declared loopback backend owner. The owner is the fixed local systemd unit or an explicit external owner, not both.

The module authorizes only the Framework SSH key for `brittonr` and `root`. It does not authorize the cproof.ai key or discovered builder keys.
