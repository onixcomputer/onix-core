## Context

- An OnixOS module declares its package names statically in `interface.packages`; `onix build` resolves them through the host package index, and `output.host.packages` places them in `/run/current-system/sw`. `kiln-fleet-agent` installs `omp` this way.
- The index (`aspen3-packages.json`) maps names to store paths. The catalog lock (`aspen3-catalog.lock.ncl`) records each path's BLAKE3 over its NAR serialization and its SRI NAR hash.
- `onix build` pulls every index root into its Mantle store from the index caches; it does not read the host's `/nix/store`. Neither cache.nixos.org nor aspen1's Harmonia has `antigravity-cli`, so the first build failed with `no cache in the package index supplied 1 of 152 store roots`. `https://cache.numtide.com`, the substituter declared in the llm-agents flake's `nixConfig`, serves the path with the same NAR hash, signed `niks3.numtide.com-1`.
- aspen3 runs OnixOS from a one-shot GRUB entry that boots `qjahxmiiybp344da6glzxcp7jcfcmx5w`; the GRUB default is still NixOS generation 247. `/nix/var/onixos/profiles` does not exist, so the generation's `install-bootloader` cannot stage a trial.
- The host has no Nix daemon. The cutover agent imported its generation into `/nix/store` with `nix copy` while aspen3 still ran NixOS.

## Decisions

1. Add a single-purpose `antigravity-cli` module, like `kanata`, rather than extending `swarm-worker-toolchain` or `host-common`: those also run on aspen1, aspen2 and britton-desktop, whose indexes would then need the package.
2. Reuse `/nix/store/gv3gx68rzkz4s78y2kvfr7bg5xwhlc1m-antigravity-cli-1.5.5`, the path NixOS generation 247 links as `sw/bin/agy`. Its NAR hash and BLAKE3 come from a read-only query of the local store (`nix path-info --store 'local?read-only=true'`, `nix store dump-path | b3sum`). The same commands reproduce the lock's existing `omp` entry exactly.
3. Add cache.numtide.com, with the key from the llm-agents flake's `nixConfig`, as aspen3's third index cache rather than seeding the local Mantle store by hand, so any builder can satisfy the index. The lock pins the NAR hash and BLAKE3, so the extra source cannot change the content a build receives.
4. Build with the cutover's toolchain: onix `530a7a95`, the first `nickel-1.17.0` in the store, Mantle `qh7sfhs7`, and OnixOS `5ceaccaa` (the `graphical-user-targets` fix the running generation includes). Then compare the new generation with the running one.
5. Import the generation into `/nix/store` as root with the store's Nix 2.36.0 (the version that maintains the database), register a GC root, and activate with `switch-to-configuration test`. The bootloader and GRUB entries stay as they are.

## Verification

- The OnixOS Nickel suite (`onixos/tests.ncl`) passes against OnixOS `70843a13` (the flake pin) and `5ceaccaa`. Removing the new lock entry makes the aspen3 catalog test fail.
- The new generation differs from the running one only in `sw` and in its configuration revision.
- `switch-to-configuration dry-activate` lists the units it would restart before the live switch.
- After activation, a login shell resolves `agy` to `/run/current-system/sw/bin/agy` and `agy --help` succeeds.

## Observed activation (2026-12-17)

- Generation `g4bwrhy8zc20p06ic4j0l51qfzgdhd3v` from `04523d9f` differs from the running `qjahxmiiybp344da6glzxcp7jcfcmx5w` only by `sw/bin/agy` and the configuration revision in `onixos-host.json`.
- `switch-to-configuration test` exited 0 and started only `sysinit-reactivation.target` and `systemd-tmpfiles-resetup.service`. No running service changed its main PID apart from units that were already restart-looping.
- The activation's users step rewrote `/etc/shadow` from the generation's plan, which locks `brittonr` (`!`). `user-password-brittonr.service` sets the real hash only at boot, so the password stayed locked for about three minutes, until that unit was restarted; the hash then matched the pre-switch one. Every live switch on this host does the same until the activation preserves service-managed hashes or re-runs those units.
- The bootloader is untouched: `/run/booted-system` and the GRUB OnixOS entry still name `qjahxmiiybp344da6glzxcp7jcfcmx5w`, and GRUB's default is NixOS generation 247.
- Details: `verification.json`.
