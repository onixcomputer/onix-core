# Google's Antigravity CLI (`agy`) for native OnixOS `systemd-host` machines.
#
# Parity target: the `llm-agents` Clan instance in
# inventory/services/services.ncl, whose aspen3 package list includes
# `antigravity-cli` (modules/llm-agents/default.nix puts it in
# environment.systemPackages).
#
# The host package index maps `antigravity-cli` to the store path that the
# pinned llm-agents input builds, so `agy` in /run/current-system/sw/bin is the
# same binary NixOS installed, and the host needs no Nix to use it.
fun onix =>
  {
    interface = {
      manifest = {
        name = "onix-core/antigravity-cli",
        description = "Google Antigravity CLI (agy) from the pinned llm-agents input on the OnixOS system PATH.",
        categories = ["ai", "agents", "tools"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Adds the prebuilt llm-agents antigravity-cli package to the native OnixOS systemd-host system profile.",
          },
        ],
      },
      packages = ["antigravity-cli"],
      roles.host = {},
    },

    # r[impl onix.onixos.aspen3.antigravity_cli]
    impl = fun args =>
      {
        output.host.packages = [args.package_paths."antigravity-cli"],
      },
  } | onix.ServiceModule
