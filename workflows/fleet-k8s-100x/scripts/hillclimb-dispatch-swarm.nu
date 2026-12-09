# Node 1 of workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl
# Dispatches the Kiln agent swarm against the selected work item inside the
# disposable worktree with narrow unit claims.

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

    let dispatch_result = if $ctx.selected_work.kind == "none" {
        {
            schema: "k8s-100x.hillclimb.dispatch.v1"
            run_id: $ctx.run_id
            status: "IDLE"
            exit_code: 0
            reason: "no ready Cairn tasks, failure traces, or vein hotspots"
        }
    } else {
        let kiln_bin = ($env.KILN_FLEET_BIN? | default "kiln-fleet" | str trim)
        let res = (
            ^$kiln_bin dispatch
                --repo "onixcomputer/onix-core"
                --worktree $ctx.worktree_path
                --kind $ctx.selected_work.kind
                --target $ctx.selected_work.target
                --json
            | complete
        )
        {
            schema: "k8s-100x.hillclimb.dispatch.v1"
            run_id: $ctx.run_id
            work_kind: $ctx.selected_work.kind
            work_target: $ctx.selected_work.target
            worktree_path: $ctx.worktree_path
            status: (if $res.exit_code == 0 { "DISPATCHED" } else { "FAIL" })
            exit_code: $res.exit_code
            stdout: ($res.stdout | str trim)
            stderr: ($res.stderr | str trim)
        }
    }

    $dispatch_result | to json | save --force ($run_dir | path join "dispatch-result.json")

    print $"HILLCLIMB_RUN_DIR=($run_dir)"
    print $"HILLCLIMB_DISPATCH_STATUS=($dispatch_result.status)"
}
