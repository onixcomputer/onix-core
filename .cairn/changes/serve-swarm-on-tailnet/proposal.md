## Why

Britton asked to put the swarm behind `swarm.blr.dev`, routed to the tailnet address and not open to the public. The swarm server's iroh endpoint uses the n0 relays and n0 address lookup. Any allowlisted endpoint anywhere can reach it through the public relays, its addresses are published to n0's DNS, and clients dial its bare endpoint id.

Once that was deployed, members still dialed `<server endpoint id>@swarm.blr.dev:1119`. Britton asked for `swarm.blr.dev` itself to be the address, as `slime.onix.computer` is for slime, with the server id still pinned. He also asked for aspen1's configuration to create and maintain the records, which until then came from a one-off API call.

Britton then asked for a human-readable site at `swarm.blr.dev`, without a port in the URL.

## What Changes

- Move the renews input to a revision that adds:
  - `[iroh] relays = false` (no n0 relays or address lookup; the endpoint serves only its direct addresses) with module options `irohBindAddress` and `relays`;
  - a client `relays = false` setting that binds normally instead of to loopback;
  - `server = "<endpoint id>@<host>:<port>"`, which pins the endpoint id and takes only the addresses from DNS;
  - a client `server_id` setting: whatever `server` resolves to must name that endpoint, and a TXT answer naming another is skipped.
- Bind the swarm instance to aspen1's tailnet address, `100.100.103.95:1119`, with relays off, ordered after tailscaled.
- Add `swarm-news-dns` on aspen1. It keeps two DNS-only records in the `blr.dev` Cloudflare zone: `_iroh-news.swarm.blr.dev` TXT `"ticket=<server ticket>"`, and `swarm.blr.dev` A, which points at the site host. It replaces the hand-made A record.
- Point `swarm-news` at `swarm.blr.dev`, with `server_id` set to the clan-vars server endpoint id and `relays = false`.
- Serve a read-only site at `https://swarm.blr.dev/` from britton-desktop. Every minute it snapshots the swarm with its member identity and renders static HTML with iroh-news. static-web-server serves the HTML on loopback, and the Traefik that Tailscale already feeds with britton-desktop's tailnet port 443 routes `swarm.blr.dev` to it with a Let's Encrypt certificate and a tailnet-only allow list.
- Carry britton-air over from `deploy-swarm-news-secretspec`: it joins the tailnet, is deployed and approved. Deferred by Britton.

## Impact

- Files: `flake.nix`, `flake.lock`, `modules/swarm-news/lib.nix`, `modules/swarm-news/server.nix`, `modules/swarm-news/client.nix`, `modules/swarm-news/site.nix`, `machines/britton-desktop/configuration.nix`, `flake-outputs/_desktop-tailnet-proxy-checks.nix`, `docs/swarm-news.md`.
- Network: only tailnet members reach the swarm. aspen1, aspen3, britton-desktop and cproof-brittonr are on the tailnet; britton-air is not yet.
- DNS: two records, maintained by a unit on aspen1 with the all-zones DNS token that the `cloudflare-brittonr` tunnel already uses there. A forged TXT answer cannot redirect a member, because each member pins the server id. `swarm.blr.dev` now resolves to britton-desktop, so the `<id>@swarm.blr.dev:1119` form no longer reaches the server. Members use the TXT record.
- Site: any device on the tailnet can read the swarm's posts in a browser, not only allowlisted members. It cannot post. The site is down while britton-desktop is off.
- Slime keeps its relays and its rendered configuration bytes.
- Deployment: aspen1, then britton-desktop and aspen3.
