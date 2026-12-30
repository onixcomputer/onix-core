#!/usr/bin/env nu
# Pure-Nushell Zero-Nix Native Mantle Package Builder & Recipe Verifier.
#
# Evaluates `onixos/mantlepkgs/tier1-recipes.ncl` directly via embedded
# `mantle eval` (or `nickel export --format json` fallback), enforces all
# zero-Nix / pinned-rev / ABI-isolation / zero-secret invariants, computes
# deterministic content-addressed (CA) recipe digests, checks zero `/nix/store`
# leakage, and emits or plans native `/mantle/store` builds.
#
# Zero Python, zero Bash/POSIX shell scripts, ZERO Nix binary invocations.

const SCHEMA_VERSION = "onixos.build-mantlepkgs.v1"
const EXPECTED_CATALOG_SCHEMA = "onixos.mantlepkgs.tier1-recipes.v1"

const FLOATING_REFS = [
  "main"
  "master"
  "head"
  "latest"
  "nightly"
  "unstable"
  "develop"
  "dev"
  "canary"
  "trunk"
]

const FORBIDDEN_ENV_KEYS = [
  "LD_PRELOAD"
  "LD_LIBRARY_PATH"
  "IFS"
  "BASH_ENV"
  "ENV"
  "PROMPT_COMMAND"
  "CREDENTIALS_DIRECTORY"
]

const REQUIRED_ONIX_CORE_RECIPES = [
  "mantle"
  "onix"
  "aspen-vault"
  "onix-creds-agent"
  "molten"
  "kiln2"
  "onixos-rescue"
]

def fail [msg: string] {
  error make --unspanned { msg: $msg }
}

def normalize-abs-path [raw: string, flag_name: string]: nothing -> string {
  let trimmed = ($raw | str trim)
  if ($trimmed | is-empty) {
    fail $"($flag_name) must be a non-empty absolute path"
  }
  if not ($trimmed | str starts-with "/") {
    fail $"($flag_name) must be an absolute path: ($trimmed)"
  }
  if ($trimmed | str contains "..") {
    fail $"($flag_name) must not contain '..': ($trimmed)"
  }
  let cleaned = ($trimmed | str trim --right --char '/')
  if ($cleaned | is-empty) {
    fail $"($flag_name) cannot be '/': ($trimmed)"
  }
  $cleaned
}

def resolve-repo-root [explicit: string]: nothing -> string {
  if ($explicit | str trim | is-not-empty) {
    return ($explicit | str trim | path expand)
  }
  let cwd = (pwd)
  if (($cwd | path join "onixos/mantlepkgs/tier1-recipes.ncl") | path exists) {
    return $cwd
  }
  let script_dir = ($env.FILE_PWD? | default ($env.CURRENT_FILE? | default "" | path dirname))
  if ($script_dir | is-not-empty) {
    let candidate = ($script_dir | path join "../.." | path expand)
    if (($candidate | path join "onixos/mantlepkgs/tier1-recipes.ncl") | path exists) {
      return $candidate
    }
  }
  $cwd
}

def probe-mantle-eval [bin_path: string]: nothing -> bool {
  if ($bin_path | is-empty) or (not ($bin_path | path exists)) {
    return false
  }
  let res = (try { ^$bin_path eval --help | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
  let help = $"($res.stdout)\n($res.stderr)"
  ($res.exit_code == 0) and ($help | str contains "--receipt") and ($help | str contains "--cache-dir")
}

def find-mantle-eval [explicit: string]: nothing -> string {
  if ($explicit | str trim | is-not-empty) {
    let p = ($explicit | str trim | path expand)
    if not ($p | path exists) {
      fail $"explicit --mantle-bin does not exist: ($p)"
    }
    if not (probe-mantle-eval $p) {
      fail $"explicit --mantle-bin does not support 'mantle eval --receipt --cache-dir': ($p)"
    }
    return $p
  }
  mut cands = []
  let env_bin = ($env.MANTLE_BIN? | default "" | str trim)
  if ($env_bin | is-not-empty) {
    $cands = ($cands | append $env_bin)
  }
  let on_path = (which mantle | get -o 0.path | default "")
  if ($on_path | is-not-empty) {
    $cands = ($cands | append $on_path)
  }
  let store_hits = (
    (try { glob "/mantle/store/*-mantle-*/bin/mantle" | sort | reverse } catch { [] })
    | append (try { glob "/nix/store/*-mantle-*/bin/mantle" | sort | reverse } catch { [] })
  )
  $cands = ($cands | append $store_hits)
  for c in ($cands | uniq) {
    let resolved = (try { $c | path expand } catch { $c })
    if (probe-mantle-eval $resolved) {
      return $resolved
    }
  }
  ""
}

def find-nickel [explicit: string]: nothing -> string {
  if ($explicit | str trim | is-not-empty) {
    let p = ($explicit | str trim | path expand)
    if not ($p | path exists) {
      fail $"explicit --nickel-bin does not exist: ($p)"
    }
    return $p
  }
  let on_path = (which nickel | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    return $on_path
  }
  let mantle_hits = (try { glob "/mantle/store/*-nickel-*/bin/nickel" | sort } catch { [] })
  if ($mantle_hits | is-not-empty) {
    return ($mantle_hits | last)
  }
  let nix_hits = (try { glob "/nix/store/*-nickel-*/bin/nickel" | sort } catch { [] })
  if ($nix_hits | is-not-empty) {
    let ranked = (
      $nix_hits
      | each { |p|
          let m = ($p | parse -r 'nickel-(?<ver>[0-9]+\.[0-9]+\.[0-9]+)')
          let ver = if ($m | is-not-empty) { $m.0.ver } else { "0.0.0" }
          { path: $p, ver: $ver }
        }
      | sort-by ver path
    )
    return ($ranked | last | get path)
  }
  ""
}

def evaluate-catalog [
  catalog_path: string
  mantle_bin: string
  nickel_bin: string
]: nothing -> record<evaluator: string, evaluator_bin: string, catalog: record, raw_json: string> {
  if ($mantle_bin | is-not-empty) {
    let cache_dir = ($env.XDG_CACHE_HOME? | default ($env.HOME? | default "/tmp" | path join ".cache") | path join "mantle/nickel-eval-v1")
    mkdir $cache_dir
    let eval_res = (^$mantle_bin eval $catalog_path --cache-dir $cache_dir --receipt | complete)
    if $eval_res.exit_code != 0 {
      fail $"mantle eval failed for ($catalog_path): ($eval_res.stderr | str trim)"
    }
    let receipt = (try { $eval_res.stdout | from json } catch { null })
    if ($receipt == null) or (($receipt | get -o value) == null) {
      fail $"mantle eval --receipt returned invalid payload for ($catalog_path)"
    }
    let val = ($receipt | get value)
    return {
      evaluator: "mantle"
      evaluator_bin: $mantle_bin
      catalog: $val
      raw_json: ($val | to json --raw)
    }
  }
  if ($nickel_bin | is-not-empty) {
    let exp_res = (^$nickel_bin export --format json $catalog_path | complete)
    if $exp_res.exit_code != 0 {
      fail $"nickel export failed for ($catalog_path): ($exp_res.stderr | str trim)"
    }
    let val = ($exp_res.stdout | from json)
    return {
      evaluator: "nickel"
      evaluator_bin: $nickel_bin
      catalog: $val
      raw_json: $exp_res.stdout
    }
  }
  fail "neither embedded 'mantle eval' nor 'nickel' binary found; pass --mantle-bin or --nickel-bin"
}

def canonical-recipe-record [r: record]: nothing -> record {
  mut sorted_env = {}
  let env_rec = ($r.build.env? | default {})
  for k in ($env_rec | columns | sort) {
    $sorted_env = ($sorted_env | insert $k ($env_rec | get $k))
  }
  {
    abi: {
      build_deps: ($r.abi.build_deps? | default [] | sort)
      early_cutoff_hash_scope: ($r.abi.early_cutoff_hash_scope? | default "")
      isolated: ($r.abi.isolated? | default false)
      rpath_mode: ($r.abi.rpath_mode? | default "")
      runtime_deps: ($r.abi.runtime_deps? | default [] | sort)
    }
    build: {
      env: $sorted_env
      flags: ($r.build.flags? | default [])
      output_bins: ($r.build.output_bins? | default [])
      system: ($r.build.system? | default "")
    }
    category: ($r.category? | default "")
    name: ($r.name? | default "")
    smoke_test: {
      argv: ($r.smoke_test.argv? | default [])
      expect_exit: ($r.smoke_test.expect_exit? | default (-1))
    }
    source: {
      blake3: ($r.source.blake3? | default "")
      rev: ($r.source.rev? | default "")
      sha256: ($r.source.sha256? | default "")
      url: ($r.source.url? | default "")
    }
    version: ($r.version? | default "")
  }
}

def compute-recipe-digest [r: record]: nothing -> string {
  let canon = (canonical-recipe-record $r)
  $"onixos.mantlepkgs.ca-recipe.v1\n($canon | to json --raw)" | hash sha256
}

def validate-recipe-runtime [slug: string, r: record]: nothing -> list<string> {
  mut errs = []
  let serialized = ($r | to json --raw)
  if ($serialized | str contains "/nix/store") {
    $errs = ($errs | append $"recipe '($slug)': /nix/store leakage detected")
  }
  if ($r.name? | default "") != $slug {
    $errs = ($errs | append $"recipe '($slug)': name mismatch")
  }
  let rev = ($r.source.rev? | default "")
  if ($rev | is-empty) or (($rev | str lowercase) in $FLOATING_REFS) {
    $errs = ($errs | append $"recipe '($slug)': floating or empty source.rev '($rev)'")
  }
  let url = ($r.source.url? | default "")
  if (not ($url | str starts-with "https://")) or ($url =~ '(?i)/(refs/heads/|main|master|head|latest|nightly)(/|\.tar|\.zip|$)') {
    $errs = ($errs | append $"recipe '($slug)': unpinned or non-https source.url '($url)'")
  }
  let b3 = ($r.source.blake3? | default "")
  if not ($b3 =~ '^[0-9a-f]{64}$') {
    $errs = ($errs | append $"recipe '($slug)': invalid source.blake3")
  }
  let sri = ($r.source.sha256? | default "")
  if not ($sri =~ '^sha256-[A-Za-z0-9+/]{43}=$') {
    $errs = ($errs | append $"recipe '($slug)': invalid source.sha256")
  }
  if ($r.abi.isolated? | default false) != true {
    $errs = ($errs | append $"recipe '($slug)': abi.isolated must be true")
  }
  if ($r.abi.rpath_mode? | default "") != "origin" {
    $errs = ($errs | append $"recipe '($slug)': abi.rpath_mode must be 'origin'")
  }
  if ($r.abi.early_cutoff_hash_scope? | default "") != "public_abi" {
    $errs = ($errs | append $"recipe '($slug)': abi.early_cutoff_hash_scope must be 'public_abi'")
  }
  let env_keys = ($r.build.env? | default {} | columns)
  for k in $env_keys {
    if ($k in $FORBIDDEN_ENV_KEYS) or ($k | str starts-with "DYLD_") or ($k | str starts-with "ASPEN_VAULT_IROH_") {
      $errs = ($errs | append $"recipe '($slug)': forbidden build.env key '($k)'")
    }
  }
  let all_deps = (($r.abi.build_deps? | default []) | append ($r.abi.runtime_deps? | default []))
  for d in $all_deps {
    let low = ($d | str lowercase)
    if ($low == "nix") or ($low == "nixpkgs") or ($low =~ '^nix[-_]|[-_]nix$|^nixpkgs[-_]') {
      $errs = ($errs | append $"recipe '($slug)': forbidden Nix dependency '($d)'")
    }
  }
  let smoke_argv = ($r.smoke_test.argv? | default [])
  let out_bins = ($r.build.output_bins? | default [])
  if ($smoke_argv | is-empty) or ($out_bins | is-empty) or (not (($smoke_argv | first) in $out_bins)) {
    $errs = ($errs | append $"recipe '($slug)': smoke_test.argv[0] must match build.output_bins")
  }
  if ($r.smoke_test.expect_exit? | default (-1)) != 0 {
    $errs = ($errs | append $"recipe '($slug)': smoke_test.expect_exit must be 0")
  }
  $errs
}

def build-step-command [r: record]: nothing -> list<string> {
  let sys = ($r.build.system? | default "")
  let flags = ($r.build.flags? | default [])
  match $sys {
    "cargo" => (["cargo", "build"] | append $flags)
    "meson" => (["meson", "setup", "build"] | append $flags)
    "cmake" => (["cmake", "-B", "build"] | append $flags)
    "go" => (["go", "build"] | append $flags)
    _ => (fail $"unsupported build system '($sys)'")
  }
}

def make-recipe-entry [slug: string, r: record, dest_store: string]: nothing -> record {
  let digest = (compute-recipe-digest $r)
  let short32 = ($digest | str substring 0..31)
  let store_name = $"($r.name)-($r.version)"
  let ca_store_path = ($dest_store | path join $"($short32)-($store_name)")
  {
    slug: $slug
    name: $r.name
    version: $r.version
    category: $r.category
    build_system: $r.build.system
    source_url: $r.source.url
    source_rev: $r.source.rev
    source_blake3: $r.source.blake3
    source_sha256: $r.source.sha256
    output_bins: $r.build.output_bins
    smoke_test: $r.smoke_test
    abi_rpath_mode: $r.abi.rpath_mode
    ca_recipe_digest: $digest
    ca_store_path_preview: $ca_store_path
    build_argv: (build-step-command $r)
    onix_owned: ($slug in $REQUIRED_ONIX_CORE_RECIPES)
  }
}

def main [
  --repo: string = ""                  # Path to onix-core repository root (auto-detected if omitted)
  --catalog: string = ""               # Explicit path to tier1-recipes.ncl
  --list                               # List all available recipes and their deterministic CA digests
  --package: string = ""               # Filter or build a single recipe slug (e.g. mantle, helix, kiln2)
  --dry-run                            # Emit deterministic zero-Nix build plans without mutating /mantle/store
  --verify-only                        # Strictly verify catalog contracts, zero /nix/store leakage, and CA digests
  --dest-store: string = "/mantle/store" # Target Mantle store prefix (/nix/store forbidden)
  --mantle-bin: string = ""            # Optional explicit path to pure-Rust mantle binary
  --nickel-bin: string = ""            # Optional explicit path to nickel binary (fallback)
  --json                               # Emit structured JSON report
]: nothing -> nothing {
  let t0 = (date now)

  let dest_store_norm = (normalize-abs-path $dest_store "--dest-store")
  if ($dest_store_norm == "/nix/store") or ($dest_store_norm | str starts-with "/nix/store/") {
    fail $"--dest-store must not target /nix/store: ($dest_store_norm)"
  }

  let repo_root = (resolve-repo-root $repo)
  let catalog_path = if ($catalog | str trim | is-not-empty) {
    $catalog | str trim | path expand
  } else {
    $repo_root | path join "onixos/mantlepkgs/tier1-recipes.ncl"
  }
  if not ($catalog_path | path exists) {
    fail $"recipe catalog not found: ($catalog_path)"
  }

  let pkg_filter = ($package | str trim)
  if ($pkg_filter | is-not-empty) {
    if not ($pkg_filter =~ '^[a-z][a-z0-9_-]{0,63}$') {
      fail $"invalid --package slug '($pkg_filter)': must match ^[a-z][a-z0-9_-]{0,63}$"
    }
  }

  let mantle_bin = (find-mantle-eval $mantle_bin)
  let nickel_bin = if ($mantle_bin | is-empty) { (find-nickel $nickel_bin) } else { "" }
  let eval_out = (evaluate-catalog $catalog_path $mantle_bin $nickel_bin)
  let cat = $eval_out.catalog

  mut violations = []
  if ($cat.schema? | default "") != $EXPECTED_CATALOG_SCHEMA {
    $violations = ($violations | append $"unexpected catalog schema '($cat.schema? | default "")' (expected ($EXPECTED_CATALOG_SCHEMA))")
  }
  if ($cat.version? | default 0) != 1 {
    $violations = ($violations | append $"unexpected catalog version '($cat.version? | default 0)' (expected 1)")
  }
  if ($cat.target_store_prefix? | default "") != "/mantle/store" {
    $violations = ($violations | append $"catalog target_store_prefix must be '/mantle/store'")
  }

  let nix_leak = ($eval_out.raw_json | str contains "/nix/store")
  if $nix_leak {
    $violations = ($violations | append "catalog JSON contains forbidden '/nix/store' reference")
  }

  let recipes_rec = ($cat.recipes? | default {})
  let all_slugs = ($recipes_rec | columns | sort)
  for req in $REQUIRED_ONIX_CORE_RECIPES {
    if not ($req in $all_slugs) {
      $violations = ($violations | append $"missing required Onix-core recipe '($req)'")
    }
  }

  if ($pkg_filter | is-not-empty) and (not ($pkg_filter in $all_slugs)) {
    fail $"unknown --package slug '($pkg_filter)'; available: ($all_slugs | str join ', ')"
  }

  let selected_slugs = if ($pkg_filter | is-not-empty) { [$pkg_filter] } else { $all_slugs }

  mut entries = []
  for slug in $selected_slugs {
    let r = ($recipes_rec | get $slug)
    let r_errs = (validate-recipe-runtime $slug $r)
    $violations = ($violations | append $r_errs)
    $entries = ($entries | append (make-recipe-entry $slug $r $dest_store_norm))
  }

  let digest_lines = ($entries | each { |e| $"($e.slug)=($e.ca_recipe_digest)" } | str join "\n")
  let catalog_digest = ($"($EXPECTED_CATALOG_SCHEMA)\n($digest_lines)" | hash sha256)

  let mode = if $verify_only {
    "verify-only"
  } else if $list {
    "list"
  } else if $dry_run {
    "dry-run"
  } else {
    "plan"
  }

  if ($mode == "plan") and ($pkg_filter | is-empty) {
    fail "specify --list, --verify-only, --dry-run, or --package <slug> to target a build"
  }

  let passed = ($violations | is-empty)
  let elapsed_ms = ((((date now) - $t0) / 1ms) | math round --precision 2)

  let build_plans = if ($mode in ["dry-run", "plan"]) {
    $entries
    | each { |e|
        {
          slug: $e.slug
          version: $e.version
          ca_recipe_digest: $e.ca_recipe_digest
          ca_store_path: $e.ca_store_path_preview
          steps: [
            { stage: "fetch_and_verify", url: $e.source_url, rev: $e.source_rev, blake3: $e.source_blake3, sha256: $e.source_sha256 }
            { stage: "compile", build_system: $e.build_system, argv: $e.build_argv }
            { stage: "relocate", argv: ["mantle", "elf", "make-relocatable", "--mode", $e.abi_rpath_mode, "--json", $e.ca_store_path_preview] }
            { stage: "ingest", argv: ["mantle", "store", "add-path", "--store", $dest_store_norm, "--store-prefix", $dest_store_norm, "--json", $e.ca_store_path_preview] }
            { stage: "smoke_test", argv: $e.smoke_test.argv, expect_exit: $e.smoke_test.expect_exit }
          ]
        }
      }
  } else {
    []
  }

  let report = {
    schema: $SCHEMA_VERSION
    mode: $mode
    passed: $passed
    catalog_path: $catalog_path
    catalog_schema: ($cat.schema? | default "")
    target_store_prefix: ($cat.target_store_prefix? | default "")
    dest_store: $dest_store_norm
    evaluator: $eval_out.evaluator
    evaluator_bin: $eval_out.evaluator_bin
    nix_invocations: 0
    nix_store_leak_detected: $nix_leak
    total_catalog_recipes: ($all_slugs | length)
    selected_recipes_count: ($entries | length)
    onix_owned_recipes_count: ($entries | where { |e| $e.onix_owned } | length)
    catalog_ca_digest: $catalog_digest
    elapsed_ms: $elapsed_ms
    violations: $violations
    recipes: $entries
    build_plans: $build_plans
  }

  if $json {
    print ($report | to json --indent 2)
  } else {
    print $"=== Mantle Zero-Nix Package Catalog \(($mode), ($elapsed_ms) ms, nix_invocations=0\) ==="
    print $"  evaluator      : ($eval_out.evaluator) \(($eval_out.evaluator_bin)\)"
    print $"  catalog        : ($catalog_path)"
    print $"  recipes        : ($entries | length)/($all_slugs | length) \(onix-owned: ($report.onix_owned_recipes_count)\)"
    print $"  catalog_digest : ($catalog_digest)"
    print $"  /nix/store leak: ($nix_leak)"
    if $list or $dry_run or ($mode == "plan") {
      for e in $entries {
        let short_dig = ($e.ca_recipe_digest | str substring 0..11)
        print $"  - ($e.slug) ($e.version) [($e.category)/($e.build_system)] ca=($short_dig) bins=($e.output_bins | str join ',')"
      }
    }
    if not $passed {
      for v in $violations {
        print $"  FAIL: ($v)"
      }
      print "VERDICT: FAIL"
    } else {
      print "VERDICT: PASS"
    }
  }

  if not $passed {
    exit 1
  }
}
