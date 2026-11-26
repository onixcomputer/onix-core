## Phase 1: renews

- [x] [serial] Add relay-less servers and clients, module options and the pinned `<id>@<host>:<port>` form to renews (`f3869a9`). After the first aspen1 switch showed a stray `[::]` socket and a port-mapper socket, bind only `bind_addr` and turn off port mapping without relays (`7c7681d`). Test, push and pin `7c7681d`. r[onix.swarm_news.server] r[onix.swarm_news.client]
- [x] [serial] Add the client `server_id` pin to renews (`320d6aa`): check it against tickets, pinned hosts, TXT answers and the cache, and skip a TXT answer that names another endpoint without caching it. Test, push and pin it. r[onix.swarm_news.client]
- [x] [serial] Add `--title` to `iroh-news render` and `snapshot --html` (`05b71c3`, default `slime`), so the swarm site is headed "swarm". Test, push and pin it. r[onix.swarm_news.site]

## Phase 2: Configuration

- [x] [serial] Bind the swarm instance to aspen1's tailnet address with relays off, ordered after tailscaled. r[onix.swarm_news.server]
- [x] [serial] Add the DNS-only A record `swarm.blr.dev` → `100.100.103.95` (by hand; `swarm-news-dns` below takes it over). r[onix.swarm_news.server]
- [x] [serial] Point `swarm-news` at `<server endpoint id>@swarm.blr.dev:1119` with relays off and document it (replaced by the `server_id` form below). r[onix.swarm_news.client]
- [x] [serial] Add `swarm-news-dns` on aspen1. It keeps `swarm.blr.dev` A and `_iroh-news.swarm.blr.dev` TXT `ticket=` from the running server, runs on ticket change and hourly, and refuses a ticket for another key. r[onix.swarm_news.server]
- [x] [serial] Point `swarm-news` at `swarm.blr.dev` with `server_id` from clan vars and relays off, and document it. r[onix.swarm_news.client]
- [x] [serial] Add the read-only site on britton-desktop: a minutely snapshot and render as its member identity, static-web-server on loopback, and a Traefik `swarm.blr.dev` router with a Let's Encrypt certificate, the tailnet allow list and a CSP. Point `swarm.blr.dev`'s A record at britton-desktop, and extend the desktop proxy contract check. r[onix.swarm_news.site] r[onix.swarm_news.server]

## Phase 3: Deploy

- [x] [serial] Deploy aspen1, britton-desktop and aspen3, and check that the swarm answers only on the tailnet. r[onix.swarm_news.server] r[onix.swarm_news.client]
- [x] [serial] Deploy the `server_id` revision to aspen1, britton-desktop and aspen3. Check that `swarm-news-dns` publishes both records, `swarm-news` works on both members through `swarm.blr.dev`, and a config pinning another id is refused. r[onix.swarm_news.server] r[onix.swarm_news.client]
- [x] [serial] Deploy the site: aspen1 (A record), then britton-desktop. Check the certificate, the headers, the rendered groups and articles, and that a new post appears within about a minute. r[onix.swarm_news.site] r[onix.swarm_news.server]
- [ ] [serial] Join britton-air to the tailnet, deploy it, approve its endpoint from britton-desktop and read the swarm from it (deferred by Britton). r[onix.swarm_news.client]
