#!/usr/bin/env nu
# Atomic Lattice Stage 1: Validate or update onixos/packages/llm-agents/versions.ncl
# from discovery.json. Defaults to check-only unless --apply is passed.

def fetch-sha256-sri [url: string] {
  let raw_hex = (http get --raw $url | hash sha256)
  let b64 = ($raw_hex | decode hex | encode base64)
  $"sha256-($b64)"
}

def render-pkg [name: string, rec: record] {
  let key = if ($name =~ '^[a-zA-Z_][a-zA-Z0-9_]*$') { $name } else { $"\"($name)\"" }
  let rel_line = if ("release_id" in $rec) and (($rec.release_id | str length) > 0) {
    $"      release_id = \"($rec.release_id)\",\n"
  } else {
    ""
  }
  $"    ($key) = {\n      version = \"($rec.version)\",\n($rel_line)      url = \"($rec.url)\",\n      hash = \"($rec.hash)\",\n      binary_name = \"($rec.binary_name)\",\n    },"
}

def main [
  --repo: string = "/home/brittonr/git/onix-core"
  --out-dir: string = "/tmp/onixos-llm-agents-updater"
  --apply
] {
  let disc = (open ($out_dir | path join "discovery.json"))
  let versions_file = ($repo | path join "onixos/packages/llm-agents/versions.ncl")

  if $apply {
    let updated = if ($disc.upstream."antigravity-hub".hash | is-empty) {
      let sri = (fetch-sha256-sri $disc.upstream."antigravity-hub".url)
      $disc.upstream | upsert "antigravity-hub" ($disc.upstream."antigravity-hub" | upsert hash $sri)
    } else {
      $disc.upstream
    }
    let blocks = (
      ["antigravity-cli", "antigravity-hub", "claude-code", "codex", "omp"]
      | each {|k| render-pkg $k ($updated | get $k) }
      | str join "\n"
    )
    let header = (open --raw $versions_file | split row "  packages | { _ : AgentRelease } = {" | first)
    let rendered = $"($header)  packages | { _ : AgentRelease } = {\n($blocks)\n  },\n}\n"
    $rendered | save -f $versions_file
    print $"LOCK_VERSIONS_APPLIED=($versions_file)"
  } else {
    print "LOCK_VERSIONS_MODE=check-only"
  }

  ^nickel eval $versions_file | ignore
  print "LOCK_VERSIONS_VALID=true"
}
