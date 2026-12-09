# Nodes 6 (commit) & 7 (rollback) of workflows/fleet-k8s-100x/fleet-rollout.ncl
# Commits the generation & writes a Cairn evidence receipt on PASS, or
# auto-rolls back to previous_generation & emits kiln.failure-trace.v1 on FAIL.

def extract_run_dir [stdin_text: string] {
    let matches = (
        $stdin_text
        | parse -r 'FLEET_ROLLOUT_RUN_DIR=(?P<dir>[^\s"\\]+)'
        | get dir
        | uniq
    )
    if ($matches | length) != 1 {
        error make { msg: $"fail-closed: expected 1 unique FLEET_ROLLOUT_RUN_DIR on stdin, got ($matches | to json -r)" }
    }
    $matches | first
}

def blake3_file [path: string] {
    let res = (^b3sum --no-names $path | complete)
    if $res.exit_code != 0 {
        error make { msg: $"fail-closed: b3sum failed on ($path): ($res.stderr | str trim)" }
    }
    $"blake3:($res.stdout | str trim)"
}

def main [--mode: string] {
    let stdin_text = ($in | default "")
    let run_dir = (extract_run_dir $stdin_text)
    let ctx = (open ($run_dir | path join "rollout-context.json"))
    let deploy = (open ($run_dir | path join "deploy-host.json"))
    let smoke = (open ($run_dir | path join "smoke-verify.json"))

    let evidence_path = ($env.CAIRN_EVIDENCE_OUT? | default ($run_dir | path join "cairn-rollout-evidence.json") | str trim)

    if $mode == "commit" {
        # Release Kiln drain hold after live smoke PASS.
        let _undrain = (^kiln-fleet undrain $ctx.host | complete)
        let payload_path = ($run_dir | path join "cairn-rollout-evidence.payload.json")
        let payload = {
            schema: "cairn.fleet-rollout.evidence.v1"
            run_id: $ctx.run_id
            host: $ctx.host
            candidate_commit: $ctx.candidate_commit
            gen_manifest_blake3: $ctx.gen_manifest_blake3
            chaos_receipt_blake3: $ctx.chaos_receipt_blake3
            active_generation: $deploy.active_generation
            previous_generation: $deploy.previous_generation
            smoke_verdict: $smoke.verdict
            outcome: "COMMITTED"
            recorded_at: (date now | format date '%Y-%m-%dT%H:%M:%SZ')
        }
        $payload | to json | save --force $payload_path
        let evidence_blake3 = (blake3_file $payload_path)
        ($payload | insert evidence_blake3 $evidence_blake3) | to json | save --force $evidence_path

        print $"FLEET_ROLLOUT_RUN_DIR=($run_dir)"
        print $"CAIRN_EVIDENCE_PATH=($evidence_path)"
        print $"CAIRN_EVIDENCE_BLAKE3=($evidence_blake3)"
        print "FLEET_ROLLOUT_OUTCOME=COMMITTED"
    } else if $mode == "rollback" {
        let onix_p = (which onix)
        let rollback_res = if (not ($onix_p | is-empty)) and (not ($deploy.previous_generation | is-empty)) {
            ^($onix_p | first | get path) rollback $ctx.host --generation $deploy.previous_generation | complete
        } else {
            { exit_code: 1, stdout: "", stderr: "onix binary or previous_generation unavailable for rollback" }
        }
        let _undrain = (^kiln-fleet undrain $ctx.host | complete)

        let trace_path = ($run_dir | path join "kiln.failure-trace.v1.json")
        {
            schema: "kiln.failure-trace.v1"
            source_workflow: "fleet-rollout"
            run_id: $ctx.run_id
            host: $ctx.host
            candidate_commit: $ctx.candidate_commit
            gen_manifest_blake3: $ctx.gen_manifest_blake3
            chaos_receipt_blake3: $ctx.chaos_receipt_blake3
            smoke_checks: $smoke.checks
            rolled_back_to: $deploy.previous_generation
            rollback_exit_code: $rollback_res.exit_code
            rollback_stderr: ($rollback_res.stderr | str trim)
            recorded_at: (date now | format date '%Y-%m-%dT%H:%M:%SZ')
        } | to json | save --force $trace_path

        {
            schema: "cairn.fleet-rollout.evidence.v1"
            run_id: $ctx.run_id
            host: $ctx.host
            candidate_commit: $ctx.candidate_commit
            outcome: "ROLLED_BACK"
            rolled_back_to: $deploy.previous_generation
            failure_trace_path: $trace_path
            recorded_at: (date now | format date '%Y-%m-%dT%H:%M:%SZ')
        } | to json | save --force $evidence_path

        print $"FLEET_ROLLOUT_RUN_DIR=($run_dir)"
        print $"KILN_FAILURE_TRACE_PATH=($trace_path)"
        print "FLEET_ROLLOUT_OUTCOME=ROLLED_BACK"
        print --stderr $"fail-closed: live smoke checks failed on ($ctx.host); rolled back to ($deploy.previous_generation)"
        exit 1
    } else {
        error make { msg: $"fail-closed: unknown mode '($mode)', expected 'commit' or 'rollback'" }
    }
}
