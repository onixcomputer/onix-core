# Runs service inline `tests` and checks the
# inventory against the OnixOS contract. `onix check` evaluates only module
# interfaces, so these tests run here (flake check `onixos-services`).
# Docker and zram behavior require the real replica lane;
# copied unit strings and package-name assertions do not exercise that behavior.
fun onix =>
  let service_modules = [
    import "services/arxiv-corpus.ncl",
    import "services/berkeley-mono-font.ncl",
    import "services/borgbackup.ncl",
    import "services/cloudflare-tunnel.ncl",
    import "services/diffusion-gemma.ncl",
    import "services/gdrive-vault.ncl",
    import "services/grafana.ncl",
    import "services/harmonia.ncl",
    import "services/home-manager-profiles.ncl",
    import "services/homepage-dashboard.ncl",
    import "services/host-common.ncl",
    import "services/host-extra.ncl",
    import "services/iroh-fleet.ncl",
    import "services/kiln-fleet-agent.ncl",
    import "services/kiln-fleet-cluster.ncl",
    import "services/laya.ncl",
    import "services/loki.ncl",
    import "services/mantle-fleet.ncl",
    import "services/matrix-synapse.ncl",
    import "services/mesh-llm.ncl",
    import "services/molten-node.ncl",
    import "services/niks3.ncl",
    import "services/nix-build-farm.ncl",
    import "services/nix-builder-ssh.ncl",
    import "services/nix-gc.ncl",
    import "services/nix-signing-key.ncl",
    import "services/onixos-builder.ncl",
    import "services/openssh-keys.ncl",
    import "services/postgresql.ncl",
    import "services/prometheus.ncl",
    import "services/radicle-node.ncl",
    import "services/renews-iroh.ncl",
    import "services/rex.ncl",
    import "services/searxng.ncl",
    import "services/slurm.ncl",
    import "services/sshd.ncl",
    import "services/swarm-news.ncl",
    import "services/tailscale.ncl",
    import "services/thunderbolt-link.ncl",
    import "services/users.ncl",
    import "services/vaultwarden.ncl",
  ]
  in
  let inventory = ((import "inventory.ncl") onix) | onix.Inventory in
  # aspen2 as an OnixOS systemd host (onixos/host/inventory.ncl).
  let host_inventory = ((import "host/inventory.ncl") onix) | onix.Inventory in
  # aspen1 full production-parity OnixOS systemd host (onixos/host/aspen1-inventory.ncl).
  let aspen1_host_inventory = ((import "host/aspen1-inventory.ncl") onix) | onix.Inventory in
  {
    services = service_modules |> std.array.map (fun module => (module onix).tests),
    instances = std.record.fields inventory.instances,
    host_instances = std.record.fields host_inventory.instances,
    aspen1_host_instances = std.record.fields aspen1_host_inventory.instances,
  }
