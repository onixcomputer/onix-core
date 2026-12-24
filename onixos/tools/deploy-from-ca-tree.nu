#!/usr/bin/env nu
# Pure-Nushell CA-Tree OnixOS deployment builder (Item 3).
#
# Zero git-archive, zero Nix, zero Python/POSIX shell scripts!
#   1. Snapshots local `onix-core` and `onixos` checkouts into Aspen CAS via
#      `mantle tree snapshot --push --cas-url ... --json`.
#   2. Updates replicated 32-byte CA roots `tree-main-onix-core` and
#      `tree-main-onixos` via `mantle root set`.
#   3. Materializes both immutable CA trees (`tree://<blake3>`) atomically into
#      `/var/lib/kiln-mantle/trees/<root>` via `mantle tree materialize`.
#   4. Prints (and with `--execute`, runs) the exact `onix build --state-dir
#      /var/lib/kiln-mantle/state ...` invocation rooted purely in the
#      materialized CA trees.

const CANONICAL_STATE_DIR = "/var/lib/kiln-mantle/state"
const DEFAULT_TREES_DIR = "/var/lib/kiln-mantle/trees"
const DEFAULT_CAS_URL = "http://127.0.0.1:7780"
const DEFAULT_UCAN_TOKEN_FILE = "/run/mantle-ca/cas-put.ucan"
const DEFAULT_PEERS_FILE = "/etc/kiln/mantle-cas-peers.json"

def normalize-hex64 [v: any]: nothing -> any {
  if $v == null {
    return null
  }
  let raw = ($v | into string | str trim)
  let stripped = ($raw | str replace -r '^(tree://|blake3:|b3:)' '')
  if (($stripped | str length) == 64) and ($stripped =~ '^[0-9a-f]{64}$') {
    $stripped
  } else {
    null
  }
}

def resolve-bin [name: string, explicit?: string] {
  if ($explicit != null) and (($explicit | str trim) | is-not-empty) {
    let p = ($explicit | str trim | path expand)
    if ($p | path exists) {
      return $p
    }
    error make { msg: $"explicit ($name) binary does not exist: ($p)" }
  }
  let on_path = (which $name | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    return $on_path
  }
  let candidates = [
    $"/run/current-system/sw/bin/($name)"
    (($env.HOME? | default "/home/brittonr") | path join $".local/bin/($name)")
  ]
  for c in $candidates {
    if ($c | path exists) {
      return $c
    }
  }
  error make { msg: $"unable to locate ($name) binary on PATH or standard locations; pass --($name)-bin <path>" }
}

def resolve-onix-core-dir [explicit?: string] {
  if ($explicit != null) and (($explicit | str trim) | is-not-empty) {
    let p = ($explicit | str trim | path expand)
    if (($p | path join "onixos/tests.ncl") | path exists) {
      return $p
    }
    error make { msg: $"--onix-core-dir does not contain onixos/tests.ncl: ($p)" }
  }
  let cwd = (pwd)
  if (($cwd | path join "onixos/tests.ncl") | path exists) {
    return $cwd
  }
  let script_dir = ($env.CURRENT_FILE? | default "" | path dirname)
  if ($script_dir | is-not-empty) {
    let cand = ($script_dir | path join "../.." | path expand)
    if (($cand | path join "onixos/tests.ncl") | path exists) {
      return $cand
    }
  }
  error make { msg: "unable to locate onix-core checkout; pass --onix-core-dir <path>" }
}

def resolve-onixos-dir [explicit?: string] {
  if ($explicit != null) and (($explicit | str trim) | is-not-empty) {
    let p = ($explicit | str trim | path expand)
    if (($p | path join "lib/onix.ncl") | path exists) {
      return $p
    }
    error make { msg: $"--onixos-dir does not contain lib/onix.ncl: ($p)" }
  }
  let home = ($env.HOME? | default "/home/brittonr")
  let candidates = [
    "/var/lib/onixos-builder/onixos"
    ($home | path join "git/OnixResearch/onixos")
    ($home | path join "git/onixcomputer/OnixOS")
    ($home | path join "git/onixos")
  ]
  for cand in $candidates {
    if (($cand | path join "lib/onix.ncl") | path exists) {
      return ($cand | path expand)
    }
  }
  error make { msg: "unable to locate OnixOS checkout (lib/onix.ncl); pass --onixos-dir <path>" }
}

def inventory-relpath-for-host [host: string, explicit?: string]: nothing -> string {
  if ($explicit != null) and (($explicit | str trim) | is-not-empty) {
    return ($explicit | str trim)
  }
  if $host == "aspen2" {
    "onixos/host/inventory.ncl"
  } else {
    $"onixos/host/($host)-inventory.ncl"
  }
}

def snapshot-push-and-materialize [
  mantle_bin: string
  src_dir: string
  root_name: string
  publisher_host: string
  cas_url: string
  peers_file: string
  trees_dir: string
  dry_run: bool
]: nothing -> record {
  if $dry_run {
    let placeholder_root = ($"($root_name):($src_dir)" | hash sha256)
    let tree_uri = $"tree://($placeholder_root)"
    let mat_dir = ($trees_dir | path join $placeholder_root)
    return {
      root_name: $root_name
      source_dir: $src_dir
      dry_run: true
      root_blake3: $placeholder_root
      tree_uri: $tree_uri
      materialized_dir: $mat_dir
      root_set_ok: true
      materialized_ok: true
    }
  }

  let snap_res = (^$mantle_bin tree snapshot $src_dir --push --cas-url $cas_url --json | complete)
  if $snap_res.exit_code != 0 {
    error make { msg: $"mantle tree snapshot --push failed for ($src_dir): ($snap_res.stderr | str trim)" }
  }
  let snap_json = (try { $snap_res.stdout | from json } catch { null })
  let root_hex = if $snap_json != null {
    normalize-hex64 ($snap_json | get -o tree_root | default ($snap_json | get -o root | default ($snap_json | get -o uri | default null)))
  } else {
    null
  }
  if $root_hex == null {
    error make { msg: $"mantle tree snapshot did not return a 64-hex BLAKE3 root for ($src_dir): ($snap_res.stdout | str trim)" }
  }

  let set_res = (^$mantle_bin root set --name $root_name --root $root_hex --host $publisher_host --cas-url $cas_url --json | complete)
  if $set_res.exit_code != 0 {
    error make { msg: $"mantle root set --name ($root_name) failed: ($set_res.stderr | str trim)" }
  }

  if ($peers_file | path exists) {
    let _sync = (try { ^$mantle_bin root sync --name $root_name --cas-url $cas_url --peers-file $peers_file --json | complete } catch { null })
  }

  let tree_uri = $"tree://($root_hex)"
  let mat_dir = ($trees_dir | path join $root_hex)
  mkdir $trees_dir

  mut mat_args = ["tree" "materialize" $tree_uri $mat_dir "--cas-url" $cas_url "--json"]
  if ($peers_file | path exists) {
    $mat_args = ($mat_args | append ["--peers-file" $peers_file])
  }
  let mat_res = (^$mantle_bin ...$mat_args | complete)
  if $mat_res.exit_code != 0 {
    error make { msg: $"mantle tree materialize ($tree_uri) -> ($mat_dir) failed: ($mat_res.stderr | str trim)" }
  }

  {
    root_name: $root_name
    source_dir: $src_dir
    dry_run: false
    root_blake3: $root_hex
    tree_uri: $tree_uri
    materialized_dir: $mat_dir
    root_set_ok: true
    materialized_ok: ($mat_dir | path exists)
    snapshot: $snap_json
  }
}

def main [
  --host: string = "aspen2"                         # Target OnixOS fleet host to build
  --onix-core-dir: string                           # Local onix-core checkout directory
  --onixos-dir: string                              # Local OnixOS checkout directory (containing lib/onix.ncl and modules/)
  --inventory: string                               # Relative inventory path inside onix-core (auto-derived per host if omitted)
  --cas-url: string = "http://127.0.0.1:7780"       # Local Aspen CAS loopback HTTP URL
  --state-dir: string = "/var/lib/kiln-mantle/state" # Unified Mantle host state directory
  --trees-dir: string = "/var/lib/kiln-mantle/trees" # Destination root for materialized CA trees
  --ucan-token-file: string = "/run/mantle-ca/cas-put.ucan" # Ed25519 UCAN bearer token path
  --peers-file: string = "/etc/kiln/mantle-cas-peers.json"  # Direct-LAN CAS peers manifest
  --mantle-bin: string                              # Explicit path to mantle executable
  --onix-bin: string                                # Explicit path to onix executable
  --publisher-host: string                          # Logical hostname recording root-set authorship
  --execute                                         # Execute the materialized CA-tree `onix build` command
  --dry-run                                         # Compute plan and print exact command without CAS mutation
  --json                                            # Emit structured JSON summary
]: nothing -> nothing {
  let t0 = (date now)

  if $state_dir != $CANONICAL_STATE_DIR {
    error make { msg: $"state-dir must equal unified canonical '($CANONICAL_STATE_DIR)', got '($state_dir)'" }
  }

  if ($ucan_token_file | path exists) {
    $env.MANTLE_CAS_UCAN_TOKEN_FILE = $ucan_token_file
  }

  let onix_core_src = (resolve-onix-core-dir $onix_core_dir)
  let onixos_src = (resolve-onixos-dir $onixos_dir)
  let mantle_exe = if $dry_run {
    ($mantle_bin | default "mantle")
  } else {
    (resolve-bin "mantle" $mantle_bin)
  }
  let onix_exe = if $execute {
    (resolve-bin "onix" $onix_bin)
  } else {
    try { resolve-bin "onix" $onix_bin } catch { "onix" }
  }
  let pub_host = if ($publisher_host != null) and (($publisher_host | str trim) | is-not-empty) {
    $publisher_host | str trim
  } else {
    try { sys host | get hostname } catch { $host }
  }

  let core_tree = (
    snapshot-push-and-materialize
      $mantle_exe
      $onix_core_src
      "tree-main-onix-core"
      $pub_host
      $cas_url
      $peers_file
      $trees_dir
      $dry_run
  )
  let onixos_tree = (
    snapshot-push-and-materialize
      $mantle_exe
      $onixos_src
      "tree-main-onixos"
      $pub_host
      $cas_url
      $peers_file
      $trees_dir
      $dry_run
  )

  let inv_rel = (inventory-relpath-for-host $host $inventory)
  let inv_path = ($core_tree.materialized_dir | path join $inv_rel)
  let lib_path = ($onixos_tree.materialized_dir | path join "lib")
  let core_services_path = ($core_tree.materialized_dir | path join "onixos/services")
  let onixos_modules_path = ($onixos_tree.materialized_dir | path join "modules")

  let build_argv = [
    $onix_exe
    "build"
    $host
    "--state-dir" $state_dir
    "--inventory" $inv_path
    "--lib" $lib_path
    "--services" $onixos_modules_path
    "--services" $core_services_path
    "--json"
  ]
  let build_cmd_str = ($build_argv | str join " ")

  mut exec_result: any = null
  if $execute and (not $dry_run) {
    let run_res = (^$onix_exe build $host --state-dir $state_dir --inventory $inv_path --lib $lib_path --services $onixos_modules_path --services $core_services_path --json | complete)
    $exec_result = {
      executed: true
      exit_code: $run_res.exit_code
      ok: ($run_res.exit_code == 0)
      stdout: ($run_res.stdout | str trim)
      stderr: ($run_res.stderr | str trim)
    }
  } else {
    $exec_result = {
      executed: false
      exit_code: null
      ok: true
    }
  }

  let elapsed_ms = ((((date now) - $t0) / 1ms) | math round --precision 2)
  let report = {
    schema: "onixos.deploy-from-ca-tree.v1"
    host: $host
    publisher_host: $pub_host
    dry_run: $dry_run
    nix_invocations: 0
    git_archive_invocations: 0
    cas_url: $cas_url
    state_dir: $state_dir
    trees_dir: $trees_dir
    ucan_token_file: $ucan_token_file
    onix_core: $core_tree
    onixos: $onixos_tree
    onix_build_argv: $build_argv
    onix_build_command: $build_cmd_str
    execution: $exec_result
    elapsed_ms: $elapsed_ms
    passed: $exec_result.ok
  }

  if $json {
    print ($report | to json)
  } else {
    print $"=== OnixOS CA-Tree Deploy Builder \(host=($host), nix_invocations=0, git_archive=0\) ==="
    print $"  tree-main-onix-core : ($core_tree.tree_uri) -> ($core_tree.materialized_dir)"
    print $"  tree-main-onixos    : ($onixos_tree.tree_uri) -> ($onixos_tree.materialized_dir)"
    print $"  state_dir           : ($state_dir)"
    print $"  onix build command  : ($build_cmd_str)"
    if $exec_result.executed {
      print $"  execution           : (if $exec_result.ok { 'PASS' } else { 'FAIL' }) \(exit=($exec_result.exit_code)\)"
      if not $exec_result.ok {
        print -e $exec_result.stderr
      }
    }
  }

  if not $exec_result.ok {
    exit ($exec_result.exit_code | default 1)
  }
}
