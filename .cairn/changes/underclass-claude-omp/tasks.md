## Phase 1: Provider

- [x] [serial] Map `underclass-claude` catalog rows to Anthropic Messages models with Claude Code headers and latest-model user agent. r[onix.underclass.claude.omp] r[onix.underclass.claude.request]
- [x] [serial] Inject the Claude Code identity block into Underclass Claude requests. r[onix.underclass.claude.request]

## Phase 2: Workstations

- [x] [serial] Deploy the provider extension to britton-desktop and verify the latest Claude models. r[onix.underclass.claude.omp]
- [x] [serial] Deploy the provider extension to aspen3 over its existing SSH tunnel and verify. r[onix.underclass.claude.omp] r[onix.underclass.claude.remote]
- [x] [serial] Install OMP, the provider extension, and the SSH tunnel on britton-air and verify. r[onix.underclass.claude.remote] r[onix.llm_agents.omp.scope]

## Phase 3: Mesh

- [x] [serial] Verify Mesh-LLM remains active on britton-desktop and aspen3 and answers chat completions. r[onix.mesh_llm.private_inference.health]
