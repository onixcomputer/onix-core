# Node 0 of workflows/fleet-k8s-100x/k8s-100x-hillclimb.ncl
# Reads the next ready Cairn task, pending kiln.failure-trace.v1 envelopes, and
# vein seam hotspots; freezes baseline commit and creates a disposable worktree.

def resolve_candidate_commit [] {
    let jj_res = (^jj log -r "@" -n 1 --no-graph -T "commit_id" | complete)
    if ($jj_res.exit_code == 0) and (not ($jj_res.stdout | str trim | is-empty)) {
        return ($jj_res.stdout | str trim)
    }
    let git_res = (^git rev-parse HEAD | complete)
    if ($git_res.exit_code == 0) and (not ($git_res.stdout | str trim | is-empty)) {
        return ($git_res.stdout | str trim)
    }
    error make { msg: "fail-closed: unable to resolve baseline commit via jj or git" }
}

def main [] {
    let repo_root = ($env.ONIX_CORE_REPO_ROOT? | default (pwd) | str trim)
    cd $repo_root

    let base_commit = (resolve_candidate_commit)
    let run_id = $"k8s-100x-hc-(date now | format date '%Y%m%dT%H%M%S%f')-($nu.pid)"
    let base_dir = ($env.HILLCLIMB_RUN_BASE? | default ($repo_root | path join "target" "k8s-100x-hillclimb") | str trim)
    let run_dir = ($env.HILLCLIMB_RUN_DIR? | default ($base_dir | path join $run_id) | str trim)
    mkdir $run_dir

    # 1. Inspect pending kiln.failure-trace.v1 envelopes (highest priority)
    let trace_dir = ($env.KILN_FAILURE_TRACE_DIR? | default ($repo_root | path join "target" "chaoscontrol-fleet-gate") | str trim)
    let pending_traces = if ($trace_dir | path exists) {
        glob $"($trace_dir)/**/kiln.failure-trace.v1.json" | sort
    } else {
        []
    }

    # 2. Query next ready Cairn changes
    let cairn_res = (^cairn list --json | complete)
    let cairn_changes = if $cairn_res.exit_code == 0 {
        try { $cairn_res.stdout | from json } catch { [] }
    } else {
        []
    }

    # 3. Query Vein seam hotspots if available
    let vein_p = (which vein)
    let vein_hotspots = if ($vein_p | is-empty) {
        { available: false, output: "" }
    } else {
        let vr = (^($vein_p | first | get path) hotspots --json | complete)
        { available: ($vr.exit_code == 0), output: ($vr.stdout | str trim) }
    }

    let selected_source = if not ($pending_traces | is-empty) {
        { kind: "failure_trace", target: ($pending_traces | last) }
    } else if not ($cairn_changes | is-empty) {
        let first_change = ($cairn_changes | first)
        { kind: "cairn_task", target: ($first_change.name? | default ($first_change | into string)) }
    } else if $vein_hotspots.available and (not ($vein_hotspots.output | is-empty)) {
        { kind: "vein_hotspot", target: "vein-top-hotspot" }
    } else {
        { kind: "none", target: "" }
    }

    # Allocate disposable ephemeral worktree via onix-worktree-gc when available.
    let wt_gc = (which onix-worktree-gc)
    let worktree_slug = $"hillclimb-($run_id)"
    let worktree_path = if ($wt_gc | is-empty) {
        $repo_root
    } else {
        let wr = (^($wt_gc | first | get path) new --repo $repo_root $worktree_slug | complete)
        if $wr.exit_code == 0 {
            let candidate_wt = ($wr.stdout | lines | last | default "" | str trim)
            if (not ($candidate_wt | is-empty)) and ($candidate_wt | path exists) {
                $candidate_wt
            } else {
                $repo_root
            }
        } else {
            $repo_root
        }
    }

    {
        schema: "k8s-100x.hillclimb.context.v1"
        run_id: $run_id
        run_dir: $run_dir
        repo_root: $repo_root
        worktree_path: $worktree_path
        disposable_worktree: ($worktree_path != $repo_root)
        base_commit: $base_commit
        selected_work: $selected_source
        pending_trace_count: ($pending_traces | length)
        vein_hotspots_available: $vein_hotspots.available
        started_at: (date now | format date '%Y-%m-%dT%H:%M:%SZ')
    } | to json | save --force ($run_dir | path join "hillclimb-context.json")

    print $"HILLCLIMB_RUN_DIR=($run_dir)"
    print $"HILLCLIMB_WORK_KIND=($selected_source.kind)"
    print $"HILLCLIMB_WORK_TARGET=($selected_source.target)"
    print $"HILLCLIMB_WORKTREE=($worktree_path)"
}
