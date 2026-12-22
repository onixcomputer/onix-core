# Clan instance arxiv-aspen2 (inventory/services/services.ncl): aspen2 only,
# bound to loopback so local mesh-llm connects with zero Tailscale dependency.
{
  arxiv-aspen2 = {
    service = "arxiv-corpus",
    roles.server.machines.aspen2.settings.host = "127.0.0.1",
  },
}
