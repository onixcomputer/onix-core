# Node 5 of workflows/fleet-k8s-100x/onixos-gen-verify.ncl
# Fail-closed verdict gate & BLAKE3-pinned onixos-gen-manifest.json emitter.

def blake3_file [path: string] {
    let res = (^b3sum --no-names $path | complete)
    if $res.exit_code != 0 {
        error make { msg: $"fail-closed: b3sum failed on ($path): ($res.stderr | str trim)" }
    }
    $"blake3:($res.stdout | str trim)"
}

def main [] {
    let stdin_text = ($in | default "")
    let matches = (
        $stdin_text
        | parse -r 'ONIXOS_GEN_RUN_DIR=(?P<dir>[^\s"\\]+)'
        | get dir
        | uniq
    )
    if ($matches | length) != 1 {
        print "ONIXOS_GEN_VERIFY_VERDICT=FAIL"
        print --stderr $"fail-closed: expected 1 unique ONIXOS_GEN_RUN_DIR on stdin, got ($matches | to json -r)"
        exit 1
    }
    let run_dir = ($matches | first)
    let meta_path = ($run_dir | path join "run-meta.json")
    let contracts_path = ($run_dir | path join "arm-contracts.json")
    let build_path = ($run_dir | path join "arm-build.json")
    let audit_path = ($run_dir | path join "arm-closure-audit.json")

    for req in [$meta_path, $contracts_path, $build_path, $audit_path] {
        if not ($req | path exists) {
            print "ONIXOS_GEN_VERIFY_VERDICT=FAIL"
            print --stderr $"fail-closed: missing required receipt ($req)"
            exit 1
        }
    }

    let meta = (open $meta_path)
    let contracts = (open $contracts_path)
    let build = (open $build_path)
    let audit = (open $audit_path)

    let binding_ok = (
        ($contracts.run_id == $meta.run_id)
        and ($contracts.candidate_commit == $meta.candidate_commit)
        and ($build.run_id == $meta.run_id)
        and ($build.candidate_commit == $meta.candidate_commit)
        and ($audit.run_id == $meta.run_id)
        and ($audit.candidate_commit == $meta.candidate_commit)
    )
    let all_pass = (
        $binding_ok
        and ($contracts.status == "PASS")
        and ($build.status == "PASS")
        and ($audit.status == "PASS")
    )
    let verdict = if $all_pass { "PASS" } else { "FAIL" }

    let payload_path = ($run_dir | path join "onixos-gen-manifest.payload.json")
    let payload = {
        schema: "onixos.gen-manifest.v1"
        run_id: $meta.run_id
        candidate_commit: $meta.candidate_commit
        host: $meta.host
        inventory: $meta.inventory
        verdict: $verdict
        closure_path: $build.closure_path
        esp_path: $build.esp_path
        esp_bytes: $audit.esp_bytes
        esp_budget_bytes: $audit.esp_budget_bytes
        required_units: $audit.required_units
        missing_units: $audit.missing_units
        zero_posix_python: $audit.zero_posix_python
        receipt_digests: {
            contracts: (blake3_file $contracts_path)
            build: (blake3_file $build_path)
            closure_audit: (blake3_file $audit_path)
        }
        generated_at: (date now | format date '%Y-%m-%dT%H:%M:%SZ')
    }
    $payload | to json | save --force $payload_path
    let manifest_blake3 = (blake3_file $payload_path)

    let manifest_path = ($env.ONIXOS_GEN_MANIFEST_OUT? | default ($run_dir | path join "onixos-gen-manifest.json") | str trim)
    ($payload | insert manifest_blake3 $manifest_blake3) | to json | save --force $manifest_path

    print $"ONIXOS_GEN_RUN_DIR=($run_dir)"
    print $"ONIXOS_GEN_MANIFEST_PATH=($manifest_path)"
    print $"ONIXOS_GEN_MANIFEST_BLAKE3=($manifest_blake3)"
    print $"ONIXOS_GEN_VERIFY_VERDICT=($verdict)"

    if not $all_pass {
        print --stderr $"fail-closed: onixos-gen-verify failed contracts=($contracts.status) build=($build.status) audit=($audit.status)"
        exit 1
    }
}
