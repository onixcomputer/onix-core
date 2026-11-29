## Why

General Borg jobs fail on Aspen1 with /var/empty lock/README permission errors because tailnet port 22 is intercepted by Tailscale SSH rather than OpenSSH's repository-restricted authorized keys. After the user brought Aspen1 online, live inspection confirmed RunSSH=true and intact forced Borg keys. Existing encryption keys decrypt the general repositories over strict, certificate-verified LAN OpenSSH. The desktop's latest archive is a March 21 .failed archive; Aspen3's repository is empty. Radicle has a healthy November 8 archive. Live OpenSSH uses a different key from the repository's raw pin, but its certificate is valid under the already-trusted Clan CA for aspen1.clan.

## What Changes

- Require OpenSSH rather than Tailscale SSH on both Borg receivers, Aspen1 and britton-desktop, using existing keys and port 22.
- Make the existing Tailscale state converge explicitly to ssh=false on Borg receivers, including already-authenticated nodes, and reject contradictory login flags.
- Authenticate general clients using the existing aspen1.clan certificate principal and strict host checking instead of replacing host keys to match stale DNS-alias pins.
- Preserve repositories, encryption keys, backup scope/retention and the previous snapshot optimization.

## Impact

- Scope: Borg server/client transport policy, focused protocol verification, and full NixOS deployment plans for Aspen1, britton-desktop and Aspen3 bound to one frozen source snapshot.
- Non-goals: no new listener/ACL, unrestricted Borg login, absolute-path workaround, key regeneration, repository reinitialization or SSD recovery.
- Authorization: the user selected full_plan, not the targeted live rollout. Build candidates and prepare read-only disruption/identity/secret/ownership checks for review. Do not activate generations, upload vars, alter SSH preferences or host trust, start backups, prune archives, restart services or mount storage. Normal retention was selected as a planning preference, not execution approval.
