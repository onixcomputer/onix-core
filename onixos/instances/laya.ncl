# Clan instance laya-aspen2 (inventory/services/services.ncl): cpu backend on
# aspen2's loopback address (matching aspen1's 127.0.0.1:7999, zero Tailscale).
# laya-aspen1 (vulkan) and laya-aspen3 stay on Clan.
{
  laya-aspen2 = {
    service = "laya",
    roles.server.machines.aspen2.settings.host = "127.0.0.1",
  },
}
