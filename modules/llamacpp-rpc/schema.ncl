{
  worker = {
    bindAddress = { type = "nullable_string", default = null, description = "Address to bind the RPC worker (null auto-selects vllmClusterNetwork.localAddress)" },
    bindInterface = { type = "nullable_string", default = null, description = "Fast-link interface for firewall scoping (null auto-selects vllmClusterNetwork.interface)" },
    port = { type = "port", default = 50052, description = "RPC worker port" },
    enableCache = { type = "bool", default = true, description = "Enable worker-side KV cache" },
    memoryBudgetGiB = { type = "number", default = 48, description = "GPU unified memory budget exposed to the RPC cluster in GiB" },
    openGlobalFirewall = { type = "bool", default = false, description = "Open RPC port on all interfaces (leave false to restrict to fast-link interface)" },
    autoStart = { type = "bool", default = true, description = "Start the RPC worker automatically on boot" },
  },
  server = {
    host = { type = "string", default = "127.0.0.1", description = "Server bind address" },
    port = { type = "port", default = 13307, description = "HTTP API port" },
    model = { type = "nullable_record", default = null, description = "Model repo/file specification" },
    rpcWorkers = { type = "array_string", default = [], description = "RPC worker addresses (host:port); empty auto-selects vllmClusterNetwork.rpcWorkerEndpoints" },
    gpuLayers = { type = "number", default = 999, description = "Number of layers to offload to GPU" },
    flashAttention = { type = "bool", default = true, description = "Enable flash attention" },
    contextSize = { type = "number", default = 32768, description = "Context window size" },
    noMmap = { type = "bool", default = true, description = "Disable mmap for model loading" },
    autoStart = { type = "bool", default = false, description = "Start the cluster spillover server on boot (false keeps it on-demand)" },
    openFirewall = { type = "bool", default = false, description = "Open the spillover server HTTP port globally" },
    extraArgs = { type = "array_string", default = [], description = "Extra llama-server arguments" },
  },
}
