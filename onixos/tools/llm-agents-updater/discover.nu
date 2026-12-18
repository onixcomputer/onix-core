#!/usr/bin/env nu
# Atomic Lattice Stage 0: Discover latest upstream releases for all 5 coding
# agents (antigravity-cli, antigravity-hub, claude-code, codex, omp) and
# compare against onixos/packages/llm-agents/versions.ncl.

def hex-to-sri [algo: string, hex_str: string] {
  let b64 = ($hex_str | decode hex | encode base64)
  $"($algo)-($b64)"
}

def github-headers [] {
  let tok = if ($env.GITHUB_TOKEN? | default "" | is-not-empty) {
    $env.GITHUB_TOKEN
  } else if ($env.GH_TOKEN? | default "" | is-not-empty) {
    $env.GH_TOKEN
  } else {
    let gh_bin = (which gh | get -o 0.path | default "")
    if ($gh_bin | is-not-empty) {
      let r = (^$gh_bin auth token | complete)
      if $r.exit_code == 0 { ($r.stdout | str trim) } else { "" }
    } else {
      ""
    }
  }
  if ($tok | is-not-empty) {
    [User-Agent "onixos-llm-agents-updater" Authorization $"Bearer ($tok)"]
  } else {
    [User-Agent "onixos-llm-agents-updater"]
  }
}

def discover-github-release [
  repo_slug: string
  asset_name: string
  tag_prefix_re: string
  binary_name: string
  current_entry: record
] {
  let headers = (github-headers)
  let api_url = $"https://api.github.com/repos/($repo_slug)/releases/latest"
  let api_res = (try {
    { ok: true, data: (http get --headers $headers $api_url) }
  } catch {|e|
    { ok: false, err: ($e | get -o msg | default "api error") }
  })
  if $api_res.ok {
    let rel = $api_res.data
    let tag = $rel.tag_name
    let ver = ($tag | str replace --regex $tag_prefix_re '')
    let asset = ($rel.assets | where name == $asset_name | first)
    let hex = ($asset.digest | str replace --regex '^sha256:' '')
    {
      version: $ver
      release_id: $tag
      url: $asset.browser_download_url
      hash: (hex-to-sri "sha256" $hex)
      binary_name: $binary_name
    }
  } else {
    # Fallback when api.github.com is rate-limited (403): resolve latest tag via
    # non-API releases/latest redirect (no 60/hr API quota).
    let redir = (^curl -fsSI -o /dev/null -w '%{redirect_url}' $"https://github.com/($repo_slug)/releases/latest" | complete)
    if $redir.exit_code != 0 {
      error make { msg: $"github discovery failed for ($repo_slug): api=($api_res.err); redirect=($redir.stderr)" }
    }
    let tag = ($redir.stdout | str trim | split row "/" | last)
    let ver = ($tag | str replace --regex $tag_prefix_re '')
    let dl_url = $"https://github.com/($repo_slug)/releases/download/($tag)/($asset_name)"
    let hash = if ($current_entry.url == $dl_url) {
      $current_entry.hash
    } else {
      let raw_hex = (http get --raw $dl_url | hash sha256)
      hex-to-sri "sha256" $raw_hex
    }
    {
      version: $ver
      release_id: $tag
      url: $dl_url
      hash: $hash
      binary_name: $binary_name
    }
  }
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
  let codex_latest = (discover-github-release "openai/codex" "codex-x86_64-unknown-linux-musl.tar.gz" '^rust-v' "codex" $current.codex)

  # 5. omp
  let omp_latest = (discover-github-release "can1357/oh-my-pi" "omp-linux-x64" '^v' "omp" $current.omp)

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
