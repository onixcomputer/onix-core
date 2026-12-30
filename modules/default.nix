{ inputs, ... }:
let
  inherit (inputs) self;

  # One checked Nickel export is shared across services and all check systems.
  schemas = self.lib.moduleSchemas;
  schemaArgs = dir: { schema = schemas.${builtins.baseNameOf dir}; };

  module_definitions = {
    "buildbot" = import ./buildbot ({ inherit inputs; } // schemaArgs ./buildbot);
    "bookshelf" = import ./bookshelf (schemaArgs ./bookshelf);
    "tailscale" = import ./tailscale (schemaArgs ./tailscale);
    "tailscale-traefik" = import ./tailscale-traefik (schemaArgs ./tailscale-traefik);
    "iroh-ssh" = import ./iroh-ssh (schemaArgs ./iroh-ssh);
    "p2p-builder-pool" = import ./p2p-builder-pool (schemaArgs ./p2p-builder-pool);
    "noble-ucm-store" = import ./noble-ucm-store (schemaArgs ./noble-ucm-store);
    "noble-execd" = import ./noble-execd (schemaArgs ./noble-execd);
    "static-server" = import ./static-server (schemaArgs ./static-server);
    "prometheus" = import ./prometheus (schemaArgs ./prometheus);
    "grafana" = import ./grafana (schemaArgs ./grafana);
    "infinity" = import ./infinity (schemaArgs ./infinity);
    "arxiv-corpus" = import ./arxiv-corpus (schemaArgs ./arxiv-corpus);
    "laya" = import ./laya (schemaArgs ./laya);
    "loki" = import ./loki (schemaArgs ./loki);
    "vaultwarden" = import ./vaultwarden (schemaArgs ./vaultwarden);
    "homepage-dashboard" = import ./homepage-dashboard (schemaArgs ./homepage-dashboard);
    "cloudflare-tunnel" = import ./cloudflare-tunnel (schemaArgs ./cloudflare-tunnel);
    "gdrive-backup" = import ./gdrive-backup (schemaArgs ./gdrive-backup);
    "calibre-server" = import ./calibre-server (schemaArgs ./calibre-server);
    "celld" = import ./celld (schemaArgs ./celld);
    "llm" = import ./llm (schemaArgs ./llm);
    "upmpdcli" = import ./upmpdcli (schemaArgs ./upmpdcli);
    "nix-build-farm" = import ./nix-build-farm (schemaArgs ./nix-build-farm);
    "nix-gc" = import ./nix-gc ({ inherit inputs; } // schemaArgs ./nix-gc);
    "niks3" = import ./niks3 (schemaArgs ./niks3);
    "kache-nix-rust" = import ./kache-nix-rust (schemaArgs ./kache-nix-rust);
    "kache-rustfs" = import ./kache-rustfs (schemaArgs ./kache-rustfs);
    "ollama" = import ./ollama (schemaArgs ./ollama);
    "open-notebook" = import ./open-notebook (schemaArgs ./open-notebook);
    "speaches" = import ./speaches (schemaArgs ./speaches);
    "sglang-diffusion" = import ./sglang-diffusion (schemaArgs ./sglang-diffusion);
    "lemonade" = import ./lemonade (schemaArgs ./lemonade);
    "mesh-llm" = import ./mesh-llm (schemaArgs ./mesh-llm);
    "radicle-ci-runner" = import ./radicle-ci-runner (schemaArgs ./radicle-ci-runner);
    "kiln-aspen-canary" = import ./kiln-aspen-canary (schemaArgs ./kiln-aspen-canary);
    "kiln-aspen-radicle-ci" = import ./kiln-aspen-radicle-ci (schemaArgs ./kiln-aspen-radicle-ci);
    "kiln-implementer" = import ./kiln-implementer (schemaArgs ./kiln-implementer);
    "radicle-node" = import ./radicle-node (schemaArgs ./radicle-node);
    "radicle-seed-replica" = import ./radicle-seed-replica (schemaArgs ./radicle-seed-replica);
    "rustfs" = import ./rustfs (schemaArgs ./rustfs);
    "cloud-hypervisor-vm" = import ./cloud-hypervisor-vm (schemaArgs ./cloud-hypervisor-vm);
    "llm-agents" = import ./llm-agents (schemaArgs ./llm-agents);
    "home-manager-profiles" = import ./home-manager-profiles (schemaArgs ./home-manager-profiles);
    "harmonia" = import ./harmonia (schemaArgs ./harmonia);
    "hermes-gateway" = import ./hermes-gateway (schemaArgs ./hermes-gateway);
    "hister" = import ./hister (schemaArgs ./hister);
    "searxng" = import ./searxng (schemaArgs ./searxng);
    "llamacpp-rpc" = import ./llamacpp-rpc (schemaArgs ./llamacpp-rpc);
    "llamacpp-server" = import ./llamacpp-server (schemaArgs ./llamacpp-server);
    "syncthing" = import ./syncthing (schemaArgs ./syncthing);
    "thunderbird" = import ./thunderbird (schemaArgs ./thunderbird);
    "tt-inference-server" = import ./tt-inference-server (schemaArgs ./tt-inference-server);
  };

  # NOTE: borgbackup-extras and matrix-synapse-cf live under modules/ but are
  # plain NixOS modules loaded via extraModules in inventory/services/, not
  # clan perInstance service definitions.  They are intentionally absent from
  # module_definitions above.

in
module_definitions
