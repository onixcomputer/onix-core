## Phase 1: Upstream module

- [x] [serial] Add named instances, credential-loaded passwords and endpoint keys, AF_NETLINK and a module evaluation check to renews (`215ebb2`). Ship the snapshot fixture that iroh-news' Nix test build needs (`a6bb3d3`). Fast-forward renews main to both. r[onix.swarm_news.server]

## Phase 2: Configuration

- [x] [serial] Pin the renews input to the multi-instance revision and preserve slime's rendered configuration. r[onix.swarm_news.server]
- [x] [serial] Add the `swarm-news` tag and its member module: endpoint key and shared password vars, the pinned `swarm-news` client and the coordination skill. r[onix.swarm_news.membership] r[onix.swarm_news.client] r[onix.swarm_news.agents]
- [x] [serial] Add aspen1's swarm instance, server key, allowlist, accounts and admin peer, plus britton-air's approved-member client, and document operations. r[onix.swarm_news.server] r[onix.swarm_news.membership]

## Phase 3: Verify

- [x] [serial] Generate the swarm vars for aspen1, aspen3 and britton-desktop, then evaluate those machines and britton-air. r[onix.swarm_news.membership] r[onix.swarm_news.client] r[onix.swarm_news.agents]
- [x] [serial] Run a local server and client smoke test over iroh covering password login, post and read, join approval and allowlist rejection. r[onix.swarm_news.client] r[onix.swarm_news.membership]
- [x] [serial] Run Cairn gates and validation and retain evidence; leave deployment to Britton. r[onix.swarm_news.server]
