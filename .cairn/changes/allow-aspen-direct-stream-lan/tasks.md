## Phase 1: Implement

- [x] [serial] Measure each host's LAN interface, address assignment and current `input-allow` chain. r[onix.aspen_direct_stream.lan.grant]
- [x] [serial] Add the `aspen-direct-stream` tag and policy JSON, register the tag, and assign it to aspen1, aspen3 and britton-desktop. r[onix.aspen_direct_stream.lan.grant] r[onix.aspen_direct_stream.lan.policy]
- [x] [serial] Evaluate each host's `extraInputRules` and build the three toplevels. r[onix.aspen_direct_stream.lan.grant.rule] r[onix.aspen_direct_stream.lan.policy.assert]

## Phase 2: Deploy and verify

- [ ] [serial] Deploy britton-desktop, aspen1 and aspen3 with Clan. r[onix.aspen_direct_stream.lan.grant]
- [ ] [serial] On each host, confirm the rule in `nft list chain inet nixos-fw input-allow`, and that its counter rises during the two-host run. r[onix.aspen_direct_stream.lan.grant.rule]
