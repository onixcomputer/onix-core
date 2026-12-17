# Pinned upstream release versions, URLs, and SRI hashes for native zero-Nix
# Mantle builds of coding agents (`agy`, `antigravity`, `claude`, `codex`, `omp`).
#
# Refreshed automatically by the Lattice DAG:
#   onixos/workflows/update-llm-agents.ncl
#
# Zero Nix / zero llm-agents.nix dependency: every entry fetches directly from
# the upstream release artifact and is verified by Mantle's fixed-output fetcher.
let SriHash =
  std.contract.from_predicate (fun v =>
    std.is_string v
    && std.string.is_match "^(sha256|sha512|blake3)-[A-Za-z0-9+/]+=*$" v
  )
in
let HttpsUrl =
  std.contract.from_predicate (fun v =>
    std.is_string v && std.string.is_match "^https://[^\\s]+$" v
  )
in
let AgentRelease = {
  version | String,
  release_id | String | optional,
  url | HttpsUrl,
  hash | SriHash,
  binary_name | String,
}
in
{
  schema_version = 1,
  system = "x86_64-linux",
  packages | { _ : AgentRelease } = {
    "antigravity-cli" = {
      version = "1.6.0",
      release_id = "1.6.0-6289397793030144",
      url = "https://storage.googleapis.com/antigravity-public/antigravity-cli/1.6.0-6289397793030144/linux-x64/cli_linux_x64.tar.gz",
      hash = "sha512-IT7EdlxtNKVwpldVq2f/s/ZIiL50geI1mHOqqoKKmb2iPouYI3WlYNBQJrUvoSpHUOeRsSm3hlmjWk/AZpyoQw==",
      binary_name = "agy",
    },
    "antigravity-hub" = {
      version = "2.41.3",
      release_id = "2.41.3-4519145484713984",
      url = "https://storage.googleapis.com/antigravity-public/antigravity-hub/2.41.3-4519145484713984/linux-x64/Antigravity.tar.gz",
      hash = "sha256-+AeRJYS1Sz8HV8mybjBb0zjNPHHuKfNBReMkQa4LLN0=",
      binary_name = "antigravity",
    },
    "claude-code" = {
      version = "2.1.352",
      url = "https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/2.1.352/linux-x64/claude",
      hash = "sha256-i8lKhG02U1HFicPiSbPBXeD0+nsX4yuQOtE32c/fovo=",
      binary_name = "claude",
    },
    codex = {
      version = "0.179.0",
      release_id = "rust-v0.179.0",
      url = "https://github.com/openai/codex/releases/download/rust-v0.179.0/codex-x86_64-unknown-linux-musl.tar.gz",
      hash = "sha256-i0ZdIchVR5g+K0x4n1wFB1t0b8/3zWdFW2VIHHjJPnQ=",
      binary_name = "codex",
    },
    omp = {
      version = "19.7.1",
      release_id = "v19.7.1",
      url = "https://github.com/can1357/oh-my-pi/releases/download/v19.7.1/omp-linux-x64",
      hash = "sha256-EImvJwNh3b0pnhoHINxcQozyN1KcyZGvlo6zyD+TDx0=",
      binary_name = "omp",
    },
  },
}
