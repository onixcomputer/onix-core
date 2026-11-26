## Phase 1: Remove unsupported configuration

- [x] [serial] Remove the obsolete systemd-initrd selector and update the stale shared SSH comment. r[onix.clan_deploy.initrd.ssh]
- [x] [serial] Remove scripted-initrd verbosity from greeter and COSMIC while preserving quiet graphical boot settings. r[onix.clan_deploy.initrd.quiet]

## Phase 2: Verify evaluated behavior

- [x] [serial] Evaluate the desktop toplevel and the six affected machine configurations, and smoke the unused COSMIC tag with current nixpkgs. r[onix.clan_deploy.initrd.evaluation]

The six shared-tag assertion checks and isolated COSMIC smoke passed. Desktop toplevel evaluation reached a separate missing `nostr-chatd` package attribute after passing the reported initrd assertions; see the design verification record.

- [x] [serial] Validate the native Cairn change and record observed configuration behavior. r[onix.clan_deploy.initrd.evaluation]

## Phase 3: Exercise deployment

- [x] [serial] Retry the intended desktop Clan deployment and record its result without rebooting. r[onix.clan_deploy.initrd.deployment]

The Clan retry passed the removed-option assertions and stopped on the separate missing `nostr-chatd` package attribute. No activation or reboot occurred.
