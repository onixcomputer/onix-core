# Node 4 of workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl
# Enforces strict promotion of gate-passing candidates or reverts disposable
# worktree, appends decisions.tsv, and emits kiln.failure-trace.v1 on failure.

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
    let gates = (open ($run_dir | path join "gate-results.json"))

    let decisions_tsv = ($ctx.repo_root | path join "target" "k8s-100x-hillclimb" "decisions.tsv")
    mkdir ($decisions_tsv | path dirname)
    if not ($decisions_tsv | path exists) {
        "timestamp\trun_id\twork_kind\twork_target\tgen_ok\tchaos_ok\tbench_ok\tverdict\n" | save --force $decisions_tsv
    }

    let ts = (date now | format date '%Y-%m-%dT%H:%M:%SZ')
    let promoted = ($gates.verdict == "PASS")
    let verdict = if $promoted { "PROMOTED" } else { "REVERTED" }

    let row = $"($ts)\t($ctx.run_id)\t($ctx.selected_work.kind)\t($ctx.selected_work.target)\t($gates.gates.onixos_gen_verify.ok)\t($gates.gates.chaoscontrol_fleet_gate.ok)\t($gates.gates.fleet_vs_k8s_benchmarks.ok)\t($verdict)\n"
    $row | save --append $decisions_tsv

    if not $promoted {
        # Emit kiln.failure-trace.v1 for the next hillclimb iteration.
        let trace_path = ($run_dir | path join "kiln.failure-trace.v1.json")
        {
            schema: "kiln.failure-trace.v1"
            source_workflow: "k8s-100x-hillclimb"
            run_id: $ctx.run_id
            base_commit: $ctx.base_commit
            selected_work: $ctx.selected_work
            gates: $gates.gates
            verdict: "REVERTED"
            generated_at: $ts
        } | to json | save --force $trace_path

        # Clean up disposable worktree only if we allocated a separate one.
        if $ctx.disposable_worktree {
            let wt_gc = (which onix-worktree-gc)
            if not ($wt_gc | is-empty) {
                let _prune = (^($wt_gc | first | get path) --apply | complete)
            }
        }
    }

    print $"HILLCLIMB_RUN_DIR=($run_dir)"
    print $"HILLCLIMB_DECISIONS_TSV=($decisions_tsv)"
    print $"HILLCLIMB_VERDICT=($verdict)"
}
