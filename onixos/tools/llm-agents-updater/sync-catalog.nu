#!/usr/bin/env nu
# Atomic Lattice Stage 3: Aggregate all 5 Mantle agent receipts, verify
# onixos/tests.ncl against OnixOS lib, and emit PASS.ok sentinel.

def main [
  --repo: string = "/home/brittonr/git/onix-core"
  --onixos-lib: string = "/home/brittonr/git/onixos/lib"
  --out-dir: string = "/tmp/onixos-llm-agents-updater"
] {
  let pkgs = ["antigravity-cli", "antigravity-hub", "claude-code", "codex", "omp"]
  mut receipts = {}
  for pkg in $pkgs {
    let f = ($out_dir | path join $"build-($pkg).json")
    if not ($f | path exists) {
      error make { msg: $"missing build receipt ($f)" }
    }
    let r = (open $f)
    if (not $r.eval_ok) or (not $r.smoke_ok) {
      error make { msg: $"arm ($pkg) did not pass eval/smoke" }
    }
    $receipts = ($receipts | insert $pkg $r)
  }

  # Verify onixos/tests.ncl passes cleanly (zero Nix, pure Nickel).
  let eval_expr = 'let onix = import "onix.ncl" in let r = (import "onixos/tests.ncl") onix in { services = std.test.assert_all r.services, aspen3_lock = r.aspen3_catalog_lock }'
  let test_res = (do { cd $repo; $eval_expr | ^nickel eval --import-path $onixos_lib } | complete)
  if $test_res.exit_code != 0 {
    error make { msg: $"onixos/tests.ncl failed: ($test_res.stderr)" }
  }

  let summary = {
    schema: "onixos.llm-agents-updater-verdict.v1"
    verdict: "PASS"
    packages: $receipts
    onixos_tests_ok: true
  }
  $summary | to json --indent 2 | save -f ($out_dir | path join "verdict.json")
  let sentinel = "UPDATER_VERDICT=PASS\narms=5/5\nonixos_tests=PASS\n"
  $sentinel | save -f ($out_dir | path join "PASS.ok")
  print -n $sentinel
}
