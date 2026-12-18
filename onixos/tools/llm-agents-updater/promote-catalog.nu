#!/usr/bin/env nu
# Atomic Lattice Stage 5 (Node 13):
#   Reads `published.json`, generates deterministically sorted candidate updates
#   for `onixos/host/aspen3-packages.json` and `onixos/host/aspen3-catalog.lock.ncl`,
#   validates both staged artifacts with pure Nickel (`nickel eval`), emits a
#   provenance receipt (`promotion-receipt.json`) and `PROMOTION_READY.ok` sentinel.
#
# Defaults to non-destructive `--check` dry-run mode (never dirties git during
# DAG test runs); pass `--apply` to atomically promote the catalog lockfiles in
# the repository and verify `onixos/tests.ncl`.

def quote-ncl-key [k: string] {
  if ($k =~ '^[a-zA-Z_][a-zA-Z0-9_-]*$') {
    $k
  } else {
    $"\"($k)\""
  }
}

def render-lock-entry [name: string, entry: record] {
  let k = (quote-ncl-key $name)
  let outputs_str = ($entry.outputs | each {|o| $"\"($o)\"" } | str join ", ")
  $"    ($k) = {\n      store_path = \"($entry.store_path)\",\n      blake3 = \"($entry.blake3)\",\n      system = '($entry.system),\n      source_rev = \"($entry.source_rev)\",\n      nar_hash = \"($entry.nar_hash)\",\n      outputs = [($outputs_str)],\n    },"
}

def b3-file [p: string] {
  (^b3sum --no-names $p | str trim)
}

def main [
  --repo: string = "/home/brittonr/git/onix-core"
  --out-dir: string = "/tmp/onixos-llm-agents-updater"
  --onixos-lib: string = "/home/brittonr/git/onixos/lib"
  --apply
  --check
] {
  let mode = if $apply { "apply" } else { "check" }
  let pub_file = ($out_dir | path join "published.json")
  if not ($pub_file | path exists) {
    error make { msg: $"missing published manifest: ($pub_file)" }
  }
  let pub = (open $pub_file)
  let pub_pkgs = $pub.packages
  if ($pub_pkgs | columns | length) == 0 {
    error make { msg: "published.json contains zero packages" }
  }

  let pkg_index_path = ($repo | path join "onixos/host/aspen3-packages.json")
  let lock_path = ($repo | path join "onixos/host/aspen3-catalog.lock.ncl")
  let current_index = (open $pkg_index_path)
  let current_lock = (^nickel export --format json $lock_path | from json)

  # Preserve header comments above the opening `{` of aspen3-catalog.lock.ncl.
  let raw_lock_lines = (open --raw $lock_path | lines)
  let header_lines = ($raw_lock_lines | take while {|line| ($line | str trim) != "{" })
  let lock_header = ($header_lines | str join "\n")

  mut next_index_pkgs = $current_index.packages
  mut next_lock_pkgs = $current_lock.packages
  mut changes = []

  for name in ($pub_pkgs | columns | sort) {
    let p = ($pub_pkgs | get $name)
    let had_old = ($name in ($current_lock.packages | columns))
    let old_store = if $had_old { ($current_lock.packages | get $name).store_path } else { "" }
    let old_nar = if $had_old { ($current_lock.packages | get $name).nar_hash } else { "" }
    let old_b3 = if $had_old { ($current_lock.packages | get $name).blake3 } else { "" }

    $next_index_pkgs = ($next_index_pkgs | upsert $name $p.store_path)
    $next_lock_pkgs = ($next_lock_pkgs | upsert $name {
      store_path: $p.store_path
      blake3: $p.blake3
      system: $p.system
      source_rev: $p.source_rev
      nar_hash: $p.nar_hash
      outputs: $p.outputs
    })
    $changes = ($changes | append {
      pkg: $name
      kind: $p.kind
      version: $p.version
      changed: ($old_store != $p.store_path)
      old_store_path: $old_store
      new_store_path: $p.store_path
      old_nar_hash: $old_nar
      new_nar_hash: $p.nar_hash
      old_blake3: $old_b3
      new_blake3: $p.blake3
    })
  }

  # Deterministic alphabetical key ordering for aspen3-packages.json.
  mut sorted_index_pkgs = {}
  for k in ($next_index_pkgs | columns | sort) {
    $sorted_index_pkgs = ($sorted_index_pkgs | insert $k ($next_index_pkgs | get $k))
  }
  let index_schema = ($current_index.schema? | default "onixos-host-package-index-v1")
  let next_index_doc = {
    caches: $current_index.caches
    packages: $sorted_index_pkgs
    schema: $index_schema
  }

  # Deterministic alphabetical key ordering for aspen3-catalog.lock.ncl.
  let final_lock_pkgs = $next_lock_pkgs
  let lock_body = (
    $final_lock_pkgs
    | columns
    | sort
    | each {|k| render-lock-entry $k ($final_lock_pkgs | get $k) }
    | str join "\n"
  )
  let next_lock_text = $"($lock_header)\n{\n  schema_version = ($current_lock.schema_version),\n  system = '($current_lock.system),\n  packages = {\n($lock_body)\n  },\n}\n"
  let next_index_text = $"($next_index_doc | to json --indent 2)\n"

  let staged_dir = ($out_dir | path join "staged")
  mkdir $staged_dir
  let staged_index = ($staged_dir | path join "aspen3-packages.json")
  let staged_lock = ($staged_dir | path join "aspen3-catalog.lock.ncl")
  $next_index_text | save -f $staged_index
  $next_lock_text | save -f $staged_lock

  # Fail-closed validation of staged catalog lockfile & package index parity.
  let eval_res = (^nickel export --format json $staged_lock | complete)
  if $eval_res.exit_code != 0 {
    error make { msg: $"staged aspen3-catalog.lock.ncl failed nickel eval: ($eval_res.stderr)" }
  }
  let parsed_staged_lock = ($eval_res.stdout | from json)
  let parsed_staged_index = (open $staged_index)

  if ($parsed_staged_index.schema? | default "") != "onixos-host-package-index-v1" {
    error make { msg: "staged aspen3-packages.json missing required schema=onixos-host-package-index-v1" }
  }
  if ("nix" in ($parsed_staged_index.packages | columns)) or ("nix-store" in ($parsed_staged_index.packages | columns)) {
    error make { msg: "zero-Nix violation: staged aspen3-packages.json contains nix/nix-store" }
  }
  if ("nix" in ($parsed_staged_lock.packages | columns)) or ("nix-store" in ($parsed_staged_lock.packages | columns)) {
    error make { msg: "zero-Nix violation: staged aspen3-catalog.lock.ncl contains nix/nix-store" }
  }
  for k in ($parsed_staged_index.packages | columns) {
    if not ($k in ($parsed_staged_lock.packages | columns)) {
      error make { msg: $"staged parity error: ($k) missing in aspen3-catalog.lock.ncl" }
    }
    let idx_p = ($parsed_staged_index.packages | get $k)
    let lock_p = ($parsed_staged_lock.packages | get $k).store_path
    if $idx_p != $lock_p {
      error make { msg: $"staged parity mismatch for ($k): ($idx_p) != ($lock_p)" }
    }
  }
  for name in ($pub_pkgs | columns) {
    let want = ($pub_pkgs | get $name)
    let got = ($parsed_staged_lock.packages | get $name)
    if ($got.store_path != $want.store_path) or ($got.nar_hash != $want.nar_hash) or ($got.blake3 != $want.blake3) {
      error make { msg: $"staged promotion mismatch for ($name)" }
    }
  }

  mut applied_tests_ok = false
  if $apply {
    cp -f $staged_index $pkg_index_path
    cp -f $staged_lock $lock_path
    let eval_expr = 'let onix = import "onix.ncl" in let r = (import "onixos/tests.ncl") onix in { aspen3_lock = r.aspen3_catalog_lock, aspen3_stack = r.aspen3_desktop_stack, recipes = r.llm_agents_mantle_recipes }'
    let test_res = (do { cd $repo; $eval_expr | ^nickel eval --import-path $onixos_lib } | complete)
    if $test_res.exit_code != 0 {
      error make { msg: $"post-apply onixos/tests.ncl failed: ($test_res.stderr)" }
    }
    $applied_tests_ok = true
  }

  let changed_count = ($changes | where changed == true | length)
  let staged_index_b3 = (b3-file $staged_index)
  let staged_lock_b3 = (b3-file $staged_lock)
  let receipt = {
    schema: "onixos.llm-agents-promotion-receipt.v1"
    generated_at: (date now | format date "%Y-%m-%dT%H:%M:%SZ")
    mode: $mode
    applied: $apply
    applied_tests_ok: $applied_tests_ok
    source_rev: $pub.source_rev
    total_promoted_packages: ($changes | length)
    changed_packages_count: $changed_count
    staged_index_path: $staged_index
    staged_index_blake3: $staged_index_b3
    staged_lock_path: $staged_lock
    staged_lock_blake3: $staged_lock_b3
    staged_validation_ok: true
    changes: $changes
  }
  $receipt | to json --indent 2 | save -f ($out_dir | path join "promotion-receipt.json")

  let sentinel = $"PROMOTION_READY=true\nmode=($mode)\npromoted_packages=($changes | length)\nchanged=($changed_count)\nstaged_index_blake3=($staged_index_b3)\nstaged_lock_blake3=($staged_lock_b3)\n"
  $sentinel | save -f ($out_dir | path join "PROMOTION_READY.ok")
  print -n $sentinel
}
