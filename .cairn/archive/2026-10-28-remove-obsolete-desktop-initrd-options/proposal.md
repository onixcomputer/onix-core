## Why

`clan m u britton-desktop` now reaches the system build but fails because the pinned nixpkgs removed scripted stage 1 and rejects definitions of `boot.initrd.systemd.enable` and `boot.initrd.verbose`. Shared initrd SSH and greeter tags still set those options. The unused COSMIC desktop tag contains the same obsolete verbosity definition.

## What Changes

- Remove the redundant systemd-initrd selector from the shared initrd SSH module and update its stale prerequisite comment.
- Remove obsolete scripted-initrd verbosity settings from both desktop tags.
- Keep initrd networking, SSH authorization and host keys, service suppression, Plymouth, and quiet kernel parameters unchanged.

## Impact

- **Files**: `inventory/tags/common/initrd-ssh.nix`, `inventory/tags/greeter.nix`, and `inventory/tags/cosmic.nix`.
- **Scope**: The six current machines using shared initrd SSH or greeter tags; COSMIC remains available without the same obsolete option.
- **Non-goals**: The separate native Spark root-mount implementation, which explicitly depends on scripted initrd hooks, requires its own boot migration and is not changed here.
- **Verification**: Evaluate the desktop toplevel and affected tag consumers, exercise COSMIC in an isolated module evaluation, validate Cairn, and retry the intended desktop deployment without rebooting.
