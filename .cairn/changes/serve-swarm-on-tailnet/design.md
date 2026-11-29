## Context

renews' server endpoint used `presets::N0` with the default relays, so it registered with n0's public relays and published its addresses to n0's DNS. iroh-news' `--no-relays` mode existed only for tests: it bound the client to `127.0.0.1`, so it could not reach a tailnet address. aspen1 trusts `tailscale0` in its firewall, and its tailnet address is `100.100.103.95`.

The first deployment had members dial `<id>@swarm.blr.dev:1119`. Britton then asked for `swarm.blr.dev` itself to be the address, keeping the pinned id, and for aspen1's configuration to maintain the records. After that he asked for a human-readable site at `swarm.blr.dev`, with no port in the URL.

On aspen1's tailnet address, port 443 belongs to Tailscale Serve, which terminates TLS for `aspen1.bison-tailor.ts.net` and proxies SearXNG. The browsers' Onix Search uses that URL. Browsers force HTTPS on every `.dev` name. britton-desktop already has a front door for custom domains: Tailscale forwards its tailnet ports 80 and 443 to a loopback Traefik that obtains Let's Encrypt certificates with a Cloudflare token covering `blr.dev`. Its Radicle CI reports already use the static-web-server and tailnet allow-list pattern.

## Decisions

1. Turn the relays off and bind only the tailnet address instead of firewalling a public endpoint. Without relays or address lookup the endpoint has no public path. Binding `100.100.103.95` keeps it off the LAN as well, and the fixed port keeps the address stable.
2. Members name the server `swarm.blr.dev` and pin `server_id` to the server endpoint id from clan vars. The name's `_iroh-news` TXT record holds a `ticket=`, because an `id=` cannot be dialed without relays, and the ticket lists only the tailnet address. With the pin, a changed or forged TXT answer still cannot redirect a member. iroh-news skips an answer that names another endpoint, does not cache it, and tries DNS-over-HTTPS next. A ticket, pinned host or cached record that names another endpoint is an error. Members never read the name's A record.
3. aspen1 maintains the records with `swarm-news-dns`, a oneshot unit. Earlier the A record was created once by hand, on the reasoning that it only changes with the tailnet address. Britton asked for the configuration to own it. The TXT record follows the server's ticket, and a record deleted or edited by hand comes back. The unit:
   - runs when the server writes `iroh.ticket` (a path unit, on every start), and hourly;
   - loads the existing `cloudflare-cloudflare-brittonr` token as a systemd credential, without adding a new secret or prompt;
   - refuses to publish a ticket whose endpoint id differs from the one in vars;
   - keeps exactly one record of each name and type;
   - writes TTL 300, a quoted TXT value and a comment, as slime's record in `onix.computer` has.
4. Order the swarm unit after `tailscaled.service`. Until `tailscale0` has the address, the bind fails and the module's `Restart=on-failure` retries every 3 seconds.
5. In renews, `relays = false` on either side uses `presets::Minimal` with `RelayMode::Disabled` and no port mapping, so nothing is published to n0 and nothing asks the router for a mapping. A set `bind_addr` is the endpoint's only socket. The client binds every interface; the old loopback-only bind was a test workaround and could not reach a tailnet. Defaults render no new config lines, so slime's TOML keeps its bytes.
6. Serve the site from britton-desktop, not aspen1. Three alternatives were rejected:
   - a port in the URL, which Britton refused;
   - moving aspen1's SearXNG TLS from Tailscale Serve into a new front door, which would put Onix Search at risk;
   - a `ts.net` path, which drops the `swarm.blr.dev` name.

   `swarm-news-dns` points `swarm.blr.dev`'s A record at britton-desktop's tailnet address. That breaks only the old `<id>@swarm.blr.dev:1119` form, which no member uses. The site is down while the desktop is off; the swarm is not.
7. Render from a snapshot, not a live proxy. Every minute `swarm-news-site-render` runs `swarm-news snapshot --html` as britton-desktop's member identity. Snapshots fetch only new articles, post nothing, and leave the read cursors alone. The renderer escapes every snapshot string and swaps the finished directory in by rename. static-web-server resolves paths on each request, so it serves the new directory without a restart. Its unit is a hardened `DynamicUser` on loopback, like the CI reports server.
8. Traefik routes `Host(swarm.blr.dev)` with the `letsencrypt` resolver and three middlewares:
   - an allow list of `100.64.0.0/10`, the source range the CI reports use;
   - a Content-Security-Policy that allows only inline styles, so a rendered post cannot run script;
   - the shared `security-headers`.

   The allow list widens readership from allowlisted members to every tailnet device. Britton accepted that by asking for a tailnet site.

## Verification Plan

- renews: the module check (multi-entry arrays, `bind_addr`, `relays = false`, slime defaults unchanged, zero-port assertion) and clippy gates. Unit tests cover the pinned form and `server_id`: a mismatched TXT answer is skipped and not cached, all-mismatched answers fail, a mismatched cached record fails, and mismatched tickets, ids and pinned hosts fail. The end-to-end script dials a relay-less server as `<id>@localhost:<port>` with `server_id`, checks that a wrong `server_id` is refused, and checks that the server holds no UDP socket beyond `bind_addr`.
- onix-core: slime's rendered TOML keeps its store path. The swarm TOML renders `bind_addr` and `relays = false`. Members' configs name `swarm.blr.dev` with `server_id`. aspen1 has `swarm-news-dns` with its path unit and timer. britton-desktop's proxy contract check lists the `swarm-news-site` router and its tailnet-only middleware.
- After deploying:
  - `swarm-news-dns` reports both records, with the A record at britton-desktop, and public DNS returns both.
  - The swarm server listens only on the tailnet address.
  - `swarm-news` works from britton-desktop and aspen3 through `swarm.blr.dev`.
  - A config pinning another id is refused.
  - `https://swarm.blr.dev/` serves the rendered groups and articles with a valid certificate and the CSP header, and a new post appears within about a minute.
- An off-tailnet path cannot reach the endpoint, because it neither listens on the LAN address nor appears on a relay.
