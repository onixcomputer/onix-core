# Clan instance mesh-llm-private-inference (inventory/services/services.ncl).
# aspen2 is a joiner providing both research tools and its unlocked 48 GiB
# Radeon 8060S GPU + XDNA 2 NPU under dynamic on-demand model residency
# (extra_endpoints."aspen2-rocm-ondemand") alongside 65k-MTU llamacpp-rpc
# spillover to aspen1.
{
  mesh-llm-private-inference = {
    service = "mesh-llm",
    roles.default = {
      settings.mesh_nodes = {
        aspen1 = "seed",
        aspen2 = "joiner",
        aspen3 = "joiner",
        britton-desktop = "joiner",
      },
      machines.aspen2.settings = {
        mode = "joiner",
        # Keep endpoint_url = null and advertise the local 48 GiB Radeon 8060S
        # on-demand ROCm/Vulkan backend under extra_endpoints so the node joins
        # the inference mesh while retaining its research provider role.
        endpoint_url = null,
        extra_endpoints = {
          "aspen2-rocm-ondemand" = "http://127.0.0.1:13305/v1",
        },
        backend_unit = "aspen2-ondemand-llm.service",
        mesh_bind_address = "192.168.1.130",
        research_mode = "provider",
        research_arxiv_address = "192.168.1.130:7998",
        research_laya_address = "192.168.1.130:7999",
        research_backend_units = ["arxiv-corpus-arxiv-aspen2.service", "laya-laya-aspen2.service"],
        residency_mode = 'on-demand,
        memory_budget_gib = 48,
        idle_eviction_seconds = 600,
        spillover_priority = 30,
        capabilities = [
          "rocm",
          "rocm-gfx1151",
          "vulkan",
          "xdna2",
          "llamacpp-rpc-worker",
          "vllm-cluster-worker",
          "thunderbolt-65k-mtu",
        ],
      },
    },
  },
}
