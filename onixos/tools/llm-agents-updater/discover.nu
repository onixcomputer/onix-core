#!/usr/bin/env nu
# Atomic Lattice Stage 0: Discover latest upstream releases for all 5 coding
# agents (antigravity-cli, antigravity-hub, claude-code, codex, omp) and
# compare against onixos/packages/llm-agents/versions.ncl.

def hex-to-sri [algo: string, hex_str: string] {
  let b64 = ($hex_str | decode hex | encode base64)
  $"($algo)-($b64)"
}

def main [
  --repo: string = "/home/brittonr/git/onix-core"
  --out-dir: string = "/tmp/onixos-llm-agents-updater"
  --force-build
] {
  mkdir $out_dir
  let versions_file = ($repo | path join "onixos/packages/llm-agents/versions.ncl")
  let current = (^nickel export --format json $versions_file | from json).packages

  # 1. antigravity-cli (agy)
  let agy_m = (http get "https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/linux_amd64.json")
  let agy_rel = ($agy_m.url | parse --regex '/antigravity-cli/([^/]+)/' | get 0.capture0)
  let agy_latest = {
    version: ($agy_m.version | into string)
    release_id: $agy_rel
    url: $agy_m.url
    hash: (hex-to-sri "sha512" $agy_m.sha512)
    binary_name: "agy"
  }

  # 2. antigravity-hub (antigravity)
  let hub_yml = (http get --raw "https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/manifest/latest-x64-linux.yml")
  let hub_rel = ($hub_yml | parse --regex '/antigravity-hub/([0-9.]+-[0-9]+)/' | get 0.capture0)
  let hub_ver = ($hub_rel | split row "-" | first)
  let hub_url = $"https://storage.googleapis.com/antigravity-public/antigravity-hub/($hub_rel)/linux-x64/Antigravity.tar.gz"
  let hub_hash = if ($current."antigravity-hub".url == $hub_url) {
    $current."antigravity-hub".hash
  } else {
    ""
  }
  let hub_latest = {
    version: $hub_ver
    release_id: $hub_rel
    url: $hub_url
    hash: $hub_hash
    binary_name: "antigravity"
  }

  # 3. claude-code (claude)
  let claude_ver = (http get --raw "https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/latest" | str trim)
  let claude_m = (http get $"https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/($claude_ver)/manifest.json")
  let claude_sha = $claude_m.platforms."linux-x64".checksum
  let claude_latest = {
    version: $claude_ver
    url: $"https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/($claude_ver)/linux-x64/claude"
    hash: (hex-to-sri "sha256" $claude_sha)
    binary_name: "claude"
  }

  # 4. codex
  let codex_rel = (http get --headers [User-Agent "onixos-llm-agents-updater"] "https://api.github.com/repos/openai/codex/releases/latest")
  let codex_tag = $codex_rel.tag_name
  let codex_ver = ($codex_tag | str replace --regex '^rust-v' '')
  let codex_asset = ($codex_rel.assets | where name == "codex-x86_64-unknown-linux-musl.tar.gz" | first)
  let codex_hex = ($codex_asset.digest | str replace --regex '^sha256:' '')
  let codex_latest = {
    version: $codex_ver
    release_id: $codex_tag
    url: $codex_asset.browser_download_url
    hash: (hex-to-sri "sha256" $codex_hex)
    binary_name: "codex"
  }

  # 5. omp
  let omp_rel = (http get --headers [User-Agent "onixos-llm-agents-updater"] "https://api.github.com/repos/can1357/oh-my-pi/releases/latest")
  let omp_tag = $omp_rel.tag_name
  let omp_ver = ($omp_tag | str replace --regex '^v' '')
  let omp_asset = ($omp_rel.assets | where name == "omp-linux-x64" | first)
  let omp_hex = ($omp_asset.digest | str replace --regex '^sha256:' '')
  let omp_latest = {
    version: $omp_ver
    release_id: $omp_tag
    url: $omp_asset.browser_download_url
    hash: (hex-to-sri "sha256" $omp_hex)
    binary_name: "omp"
  }

  let upstream = {
    "antigravity-cli": $agy_latest
    "antigravity-hub": $hub_latest
    "claude-code": $claude_latest
    codex: $codex_latest
    omp: $omp_latest
  }

  let changed = (
    ["antigravity-cli", "antigravity-hub", "claude-code", "codex", "omp"]
    | where {|k| ($current | get $k).version != ($upstream | get $k).version or ($current | get $k).url != ($upstream | get $k).url }
  )
  let proceed = (($changed | length) > 0) or $force_build

  let report = {
    schema: "onixos.llm-agents-discovery.v1"
    checked_at: (date now | format date "%Y-%m-%dT%H:%M:%SZ")
    changed_packages: $changed
    updates_available: (($changed | length) > 0)
    force_build: $force_build
    proceed: $proceed
    current: $current
    upstream: $upstream
  }
  $report | to json --indent 2 | save -f ($out_dir | path join "discovery.json")
  print $"DISCOVERY_CHANGED=($changed | str join ',')"
  print $"UPDATES_AVAILABLE=($proceed)"
}
