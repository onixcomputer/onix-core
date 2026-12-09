# Node 3 of workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl
# Trusted post-gate: runs onixos-gen-verify, chaoscontrol-fleet-gate, and
# benchmarks/fleet-vs-k8s/run.nu inside the candidate worktree.

def extract_run_dir [stdin_text: string] {
    let matches = (
        $stdin_text
        | parse -r 'HILLCLIMB_RUN_DIR=(?P<dir>[^\s"\\]+)'
        | get dir
        | uniq
    )
    if ($matches | length) != 1 {
        error make { msg: $"fail-closed: expected 1 unique HILLCLIMB_RUN_DIR on stdin, got ($matches | to json -r)" }
    }
    $matches | first
}

def main [] {
    let stdin_text = ($in | default "")
    let run_dir = (extract_run_dir $stdin_text)
    let ctx = (open ($run_dir | path join "hillclimb-context.json"))
    let dispatch = (open ($run_dir | path join "dispatch-result.json"))

    cd $ctx.worktree_path

    let gen_manifest = ($run_dir | path join "onixos-gen-manifest.json")
    let chaos_receipt = ($run_dir | path join "chaoscontrol-gate-receipt.json")
    let bench_report = ($run_dir | path join "fleet-vs-k8s-bench.json")

    # Gate 1: onixos-gen-verify via Lattice
    let gen_res = (
        with-env {
            ONIX_CORE_REPO_ROOT: $ctx.worktree_path
            ONIXOS_GEN_MANIFEST_OUT: $gen_manifest
        } {
            ^lattice run --allow-local-effects onixos-gen-verify | complete
        }
    )
    let gen_ok = (
        ($gen_res.exit_code == 0)
        and ($gen_manifest | path exists)
        and (((open $gen_manifest).verdict? | default "") == "PASS")
    )

    # Gate 2: chaoscontrol-fleet-gate via Lattice (consumes Gate 1 manifest)
    let chaos_res = if $gen_ok {
        with-env {
            ONIX_CORE_REPO_ROOT: $ctx.worktree_path
            ONIXOS_GEN_MANIFEST_PATH: $gen_manifest
            CHAOSCONTROL_RECEIPT_OUT: $chaos_receipt
        } {
            ^lattice run --allow-local-effects chaoscontrol-fleet-gate | complete
        }
    } else {
        { exit_code: 1, stdout: "", stderr: "skipped: onixos-gen-verify failed" }
    }
    let chaos_ok = (
        $gen_ok
        and ($chaos_res.exit_code == 0)
        and ($chaos_receipt | path exists)
        and (((open $chaos_receipt).verdict? | default "") == "PASS")
    )

    # Gate 3: benchmarks/fleet-vs-k8s/run.nu
    let bench_script = ($ctx.worktree_path | path join "benchmarks" "fleet-vs-k8s" "run.nu")
    let bench_res = if ($bench_script | path exists) {
        with-env {
            FLEET_VS_K8S_REPORT_OUT: $bench_report
        } {
            ^nu $bench_script | complete
        }
    } else {
        { exit_code: 2, stdout: "", stderr: $"missing benchmark script ($bench_script)" }
    }
    let bench_ok = ($bench_res.exit_code == 0)

    let all_pass = (($dispatch.status == "DISPATCHED") and $gen_ok and $chaos_ok and $bench_ok)
    let verdict = if $all_pass { "PASS" } else { "FAIL" }

    {
        schema: "k8s-100x.hillclimb.gates.v1"
        run_id: $ctx.run_id
        dispatch_status: $dispatch.status
        gates: {
            onixos_gen_verify: { ok: $gen_ok, exit_code: $gen_res.exit_code, manifest_path: $gen_manifest }
            chaoscontrol_fleet_gate: { ok: $chaos_ok, exit_code: $chaos_res.exit_code, receipt_path: $chaos_receipt }
            fleet_vs_k8s_benchmarks: { ok: $bench_ok, exit_code: $bench_res.exit_code, report_path: $bench_report }
        }
        verdict: $verdict
        evaluated_at: (date now | format date '%Y-%m-%dT%H:%M:%SZ')
    } | to json | save --force ($run_dir | path join "gate-results.json")

    print $"HILLCLIMB_RUN_DIR=($run_dir)"
    print $"HILLCLIMB_GATE_VERDICT=($verdict)"
}
