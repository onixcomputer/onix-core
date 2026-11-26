## Why

Aspen3 must remain a usable workstation without its external NVMe. The mount already has nofail, but always-on storage services pull it in, boot tmpfiles can initialize application directories beneath an absent mount, and the compiler wrapper can invoke Kache when its managed daemon is stopped. The existing SSD backup-first recovery boundary remains in force.

## What Changes

- Make the existing UUID mount manual-only, with no boot automount or automatic filesystem check.
- Group RustFS, Kache, Celld and site provisioning/ingress behind an explicit aspen3-usb-nvme.target, bound to the actual mount.
- Initialize storage directories only after verifying the mounted ext4 UUID and writable state, never on the internal filesystem underneath it.
- Keep compilation functional without the managed Kache daemon; preserve Cargo and workspace-wrapper contracts.

## Impact

- Scope: Aspen3 storage lifecycle, the managed Kache wrapper, focused runtime verification and native Cairn records. Other hosts keep their existing storage startup policy and directory permissions.
- Limits: no SSD repair, format, data migration, cluster-topology change or automatic opt-in. A reviewed activation must not mount or replay the unrecovered SSD.
