# Node 0 of workflows/fleet-k8s-100x/fleet-rollout.ncl
# Fail-closed gate requiring signed PASS receipts from BOTH onixos-gen-verify
# and chaoscontrol-fleet-gate with matching candidate_commit and manifest_blake3.

def blake3_file [path: string] {
    let res = (^b3sum --no-names $path | complete)
    if $res.exit_code != 0 {
        error make { msg: $"fail-closed: b3sum failed on ($path): ($res.stderr | str trim)" }
    }
    $"blake3:($res.stdout | str trim)"
}

def main [] {
    let repo_root = ($env.ONIX_CORE_REPO_ROOT? | default (pwd) | str trim)
    let gen_manifest_path = ($env.ONIXOS_GEN_MANIFEST_PATH? | default "" | str trim)
    let chaos_receipt_path = ($env.CHAOSCONTROL_RECEIPT_PATH? | default "" | str trim)

    if ($gen_manifest_path | is-empty) or (not ($gen_manifest_path | path exists)) {
        error make { msg: $"fail-closed: missing onixos-gen-verify manifest ONIXOS_GEN_MANIFEST_PATH='($gen_manifest_path)'" }
    }
    if ($chaos_receipt_path | is-empty) or (not ($chaos_receipt_path | path exists)) {
        error make { msg: $"fail-closed: missing chaoscontrol-fleet-gate receipt CHAOSCONTROL_RECEIPT_PATH='($chaos_receipt_path)'" }
    }

    let gen = (open $gen_manifest_path)
    let chaos = (open $chaos_receipt_path)

    let gen_schema = ($gen.schema? | default "none")
    let chaos_schema = ($chaos.schema? | default "none")
    let gen_verdict = ($gen.verdict? | default "missing")
    let chaos_verdict = ($chaos.verdict? | default "missing")
    let gen_b3 = ($gen.manifest_blake3? | default "")
    let chaos_b3 = ($chaos.receipt_blake3? | default "")
    let gen_commit = ($gen.candidate_commit? | default "")
    let chaos_commit = ($chaos.candidate_commit? | default "")
    let chaos_manifest_b3 = ($chaos.manifest_blake3? | default "")

    if $gen_schema != "onixos.gen-manifest.v1" {
        error make { msg: $"fail-closed: invalid gen manifest schema ($gen_schema)" }
    }
    if $chaos_schema != "chaoscontrol.fleet-gate.receipt.v1" {
        error make { msg: $"fail-closed: invalid chaoscontrol receipt schema ($chaos_schema)" }
    }
    if $gen_verdict != "PASS" {
        error make { msg: $"fail-closed: onixos-gen-verify verdict is ($gen_verdict), PASS required" }
    }
    if $chaos_verdict != "PASS" {
        error make { msg: $"fail-closed: chaoscontrol-fleet-gate verdict is ($chaos_verdict), PASS required" }
    }
    if ($gen_b3 | is-empty) or ($chaos_b3 | is-empty) {
        error make { msg: "fail-closed: unsigned receipt (missing manifest_blake3 or receipt_blake3)" }
    }
    if $gen_commit != $chaos_commit {
        error make { msg: $"fail-closed: candidate_commit mismatch gen=($gen_commit) chaos=($chaos_commit)" }
    }
    if $gen_b3 != $chaos_manifest_b3 {
        error make { msg: $"fail-closed: manifest_blake3 mismatch gen=($gen_b3) chaos=($chaos_manifest_b3)" }
    }

    let host = ($env.ROLLOUT_TARGET_HOST? | default ($gen.host? | default "aspen2") | str trim)
    let run_id = $"fleet-rollout-(date now | format date '%Y%m%dT%H%M%S%f')-($nu.pid)"
    let base_dir = ($env.FLEET_ROLLOUT_RUN_BASE? | default ($repo_root | path join "target" "fleet-rollout") | str trim)
    let run_dir = ($env.FLEET_ROLLOUT_RUN_DIR? | default ($base_dir | path join $run_id) | str trim)
    mkdir $run_dir

    {
        schema: "onixos.fleet-rollout.context.v1"
        run_id: $run_id
        run_dir: $run_dir
        repo_root: $repo_root
        host: $host
        inventory: ($gen.inventory? | default "onixos/host/inventory.ncl")
        candidate_commit: $gen.candidate_commit
        closure_path: ($gen.closure_path? | default "")
        gen_manifest_path: $gen_manifest_path
        gen_manifest_blake3: $gen.manifest_blake3
        gen_manifest_file_blake3: (blake3_file $gen_manifest_path)
        chaos_receipt_path: $chaos_receipt_path
        chaos_receipt_blake3: $chaos.receipt_blake3
        chaos_receipt_file_blake3: (blake3_file $chaos_receipt_path)
        verified_at: (date now | format date '%Y-%m-%dT%H:%M:%SZ')
    } | to json | save --force ($run_dir | path join "rollout-context.json")

    print $"FLEET_ROLLOUT_RUN_DIR=($run_dir)"
    print $"FLEET_ROLLOUT_HOST=($host)"
    print "FLEET_ROLLOUT_RECEIPTS=VERIFIED"
}
