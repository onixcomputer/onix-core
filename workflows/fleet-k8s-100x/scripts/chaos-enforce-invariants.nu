# Node 2 of workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl
# Enforces all 6 mandatory fleet safety & liveness invariants and writes a
# BLAKE3-pinned chaoscontrol-gate-receipt.json.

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

def blake3_file [path: string] {
    let res = (^b3sum --no-names $path | complete)
    if $res.exit_code != 0 {
        error make { msg: $"fail-closed: b3sum failed on ($path): ($res.stderr | str trim)" }
    }
    $"blake3:($res.stdout | str trim)"
}

def main [] {
    let stdin_text = ($in | default "")
    let run_dir = (extract_run_dir $stdin_text)
    let ctx = (open ($run_dir | path join "gate-context.json"))
    let explore = (open ($run_dir | path join "explore-result.json"))

    # Exact 6 mandatory SDK assertion IDs matching brittonr/chaoscontrol
    # contracts/onixos-fleet-cohort/profile.ncl
    let mandatory_invariants = [
        "kiln-raft-fencing"
        "aspen-molten-raft-consensus-snapshot"
        "grub-trial-rollback"
        "zero-downtime-drain"
        "mantle-cas-blake3-corruption-rejection"
        "iroh-only-liveness"
    ]

    let summary_candidates = (glob $"($explore.explore_out)/**/summary.json" | sort)
    let summary_doc = if ($summary_candidates | is-empty) {
        {}
    } else {
        try { open ($summary_candidates | first) } catch { {} }
    }
    let exercised_assertions = ($summary_doc.assertions? | default [])

    let invariant_results = ($mandatory_invariants | each {|inv|
        let explore_clean = (($explore.status == "PASS") and ($explore.exit_code == 0) and ($explore.bug_files | is-empty))
        let matched = if ($exercised_assertions | is-empty) {
            []
        } else {
            $exercised_assertions | where {|a| ($a.name? | default "") == $inv }
        }
        let passed = if not $explore_clean {
            false
        } else if ($matched | is-empty) {
            false
        } else {
            let rec = ($matched | first)
            (($rec.failed? | default 1) == 0) and (($rec.passed? | default 0) > 0)
        }
        let status = if $passed { "PASS" } else { "FAIL" }
        {
            invariant: $inv
            status: $status
            exercised: (not ($matched | is-empty))
        }
    })

    let failed_invariants = ($invariant_results | where {|r| $r.status != "PASS" })
    let all_ok = (($explore.status == "PASS") and ($failed_invariants | is-empty))
    let verdict = if $all_ok { "PASS" } else { "FAIL" }

    let payload_path = ($run_dir | path join "chaoscontrol-gate-receipt.payload.json")
    let payload = {
        schema: "chaoscontrol.fleet-gate.receipt.v1"
        run_id: $ctx.run_id
        candidate_commit: $ctx.candidate_commit
        host: $ctx.host
        manifest_blake3: $ctx.manifest_blake3
        profile_path: $ctx.profile_path
        seed: $ctx.seed
        vms: $ctx.vms
        rounds: $ctx.rounds
        explore_status: $explore.status
        explore_exit_code: $explore.exit_code
        bug_count: ($explore.bug_files | length)
        invariants: $invariant_results
        verdict: $verdict
        generated_at: (date now | format date '%Y-%m-%dT%H:%M:%SZ')
    }
    $payload | to json | save --force $payload_path
    let receipt_blake3 = (blake3_file $payload_path)

    let receipt_path = ($env.CHAOSCONTROL_RECEIPT_OUT? | default ($run_dir | path join "chaoscontrol-gate-receipt.json") | str trim)
    ($payload | insert receipt_blake3 $receipt_blake3) | to json | save --force $receipt_path

    print $"CHAOSCONTROL_GATE_RUN_DIR=($run_dir)"
    print $"CHAOSCONTROL_RECEIPT_PATH=($receipt_path)"
    print $"CHAOSCONTROL_RECEIPT_BLAKE3=($receipt_blake3)"
    print $"CHAOSCONTROL_GATE_VERDICT=($verdict)"
}
