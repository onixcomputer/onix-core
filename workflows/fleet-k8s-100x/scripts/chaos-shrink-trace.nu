# Node 4 of workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl
# Runs on FAIL branch: shrinks any ChaosControl bug schedule to a minimal
# deterministic seed and emits a kiln.failure-trace.v1 envelope.

def extract_run_dir [stdin_text: string] {
    let matches = (
        $stdin_text
        | parse -r 'CHAOSCONTROL_GATE_RUN_DIR=(?P<dir>[^\s"\\]+)'
        | get dir
        | uniq
    )
    if ($matches | length) != 1 {
        error make { msg: $"fail-closed: expected 1 unique CHAOSCONTROL_GATE_RUN_DIR on stdin, got ($matches | to json -r)" }
    }
    $matches | first
}

def resolve_explore_bin [] {
    let from_env = ($env.CHAOSCONTROL_EXPLORE_BIN? | default "" | str trim)
    if not ($from_env | is-empty) {
        return $from_env
    }
    let from_path = (which chaoscontrol-explore)
    if not ($from_path | is-empty) {
        return ($from_path | first | get path)
    }
    let local_bin = ($env.HOME | path join ".local" "bin" "chaoscontrol-explore")
    if ($local_bin | path exists) {
        return $local_bin
    }
    ""
}

def main [] {
    let stdin_text = ($in | default "")
    let run_dir = (extract_run_dir $stdin_text)
    let ctx = (open ($run_dir | path join "gate-context.json"))
    let explore = (open ($run_dir | path join "explore-result.json"))
    let receipt = (open ($run_dir | path join "chaoscontrol-gate-receipt.json"))

    let explore_bin = (resolve_explore_bin)
    let minimized_dir = ($run_dir | path join "minimized")
    mkdir $minimized_dir

    mut minimized_artifacts = []
    if (not ($explore_bin | is-empty)) and ($explore.kernel_path | path exists) and (not ($explore.bug_files | is-empty)) {
        for bug in $explore.bug_files {
            mut args = [
                "minimize"
                "--kernel", $explore.kernel_path
                "--bug", $bug
                "--seed", ($ctx.seed | into string)
                "--vms", ($ctx.vms | into string)
                "--ticks", ($ctx.ticks | into string)
            ]
            if (not ($explore.initrd_path | is-empty)) and ($explore.initrd_path | path exists) {
                $args = ($args | append ["--initrd", $explore.initrd_path])
            }
            let res = (^$explore_bin ...$args | complete)
            let bug_name = ($bug | path basename)
            let out_log = ($minimized_dir | path join $"($bug_name).minimize.log")
            $res.stdout | save --force $out_log
            $minimized_artifacts = ($minimized_artifacts | append {
                bug: $bug
                exit_code: $res.exit_code
                minimize_log: $out_log
            })
        }
    }

    let failed_invariants = ($receipt.invariants | where {|i| $i.status != "PASS" } | get invariant)
    let trace_path = ($env.KILN_FAILURE_TRACE_OUT? | default ($run_dir | path join "kiln.failure-trace.v1.json") | str trim)
    {
        schema: "kiln.failure-trace.v1"
        source_workflow: "chaoscontrol-fleet-gate"
        run_id: $ctx.run_id
        candidate_commit: $ctx.candidate_commit
        host: $ctx.host
        manifest_blake3: $ctx.manifest_blake3
        deterministic_seed: $ctx.seed
        vms: $ctx.vms
        rounds: $ctx.rounds
        explore_status: $explore.status
        reason: $explore.reason
        failed_invariants: $failed_invariants
        bug_files: $explore.bug_files
        minimized_artifacts: $minimized_artifacts
        reproduce_command: $"chaoscontrol-explore run --kernel ($explore.kernel_path) --seed ($ctx.seed) --vms ($ctx.vms) --rounds ($ctx.rounds) --ticks ($ctx.ticks)"
        generated_at: (date now | format date '%Y-%m-%dT%H:%M:%SZ')
    } | to json | save --force $trace_path

    print $"CHAOSCONTROL_GATE_RUN_DIR=($run_dir)"
    print $"KILN_FAILURE_TRACE_PATH=($trace_path)"
    print "CHAOSCONTROL_GATE_VERDICT=FAIL"
    print --stderr $"fail-closed: chaoscontrol-fleet-gate failed (status=($explore.status), failed_invariants=($failed_invariants | to json -r)); trace written to ($trace_path)"
    exit 1
}
