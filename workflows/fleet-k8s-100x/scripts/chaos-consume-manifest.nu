# Node 0 of workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl
# Consumes and verifies BLAKE3-pinned onixos-gen-manifest.json and validates
# ChaosControl's contracts/onixos-fleet-cohort/profile.ncl.

def find_nickel_bin [] {
    let env_bin = ($env.NICKEL_BIN? | default "" | str trim)
    if not ($env_bin | is-empty) {
        return $env_bin
    }
    let from_path = (which nickel)
    if not ($from_path | is-empty) {
        return ($from_path | first | get path)
    }
    let store_matches = (glob "/nix/store/*-nickel-*/bin/nickel")
    if not ($store_matches | is-empty) {
        return ($store_matches | sort | last)
    }
    ""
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
    let repo_root = ($env.ONIX_CORE_REPO_ROOT? | default (pwd) | str trim)
    let cc_root = ($env.CHAOSCONTROL_REPO_ROOT? | default "/home/brittonr/git/OnixResearch/chaoscontrol" | str trim)
    let profile_path = ($env.CHAOSCONTROL_COHORT_PROFILE? | default ($cc_root | path join "contracts" "onixos-fleet-cohort" "profile.ncl") | str trim)

    let stdin_manifest = (
        $stdin_text
        | parse -r 'ONIXOS_GEN_MANIFEST_PATH=(?P<path>[^\s"\\]+)'
        | get path
        | uniq
    )
    let manifest_path = if not ($env.ONIXOS_GEN_MANIFEST_PATH? | default "" | str trim | is-empty) {
        $env.ONIXOS_GEN_MANIFEST_PATH | str trim
    } else if not ($stdin_manifest | is-empty) {
        $stdin_manifest | first
    } else {
        error make { msg: "fail-closed: ONIXOS_GEN_MANIFEST_PATH not provided via env or stdin" }
    }

    if not ($manifest_path | path exists) {
        error make { msg: $"fail-closed: missing onixos-gen-manifest.json at ($manifest_path)" }
    }

    let manifest = (open $manifest_path)
    if ($manifest.schema? | default "") != "onixos.gen-manifest.v1" {
        error make { msg: $"fail-closed: unexpected manifest schema ($manifest.schema? | default 'none')" }
    }
    if ($manifest.verdict? | default "") != "PASS" {
        error make { msg: $"fail-closed: manifest verdict is ($manifest.verdict? | default 'missing'), expected PASS" }
    }

    let manifest_digest = (blake3_file $manifest_path)
    let run_id = $"chaos-gate-(date now | format date '%Y%m%dT%H%M%S%f')-($nu.pid)"
    let base_dir = ($env.CHAOSCONTROL_GATE_RUN_BASE? | default ($repo_root | path join "target" "chaoscontrol-fleet-gate") | str trim)
    let run_dir = ($env.CHAOSCONTROL_GATE_RUN_DIR? | default ($base_dir | path join $run_id) | str trim)
    mkdir $run_dir

    let nickel_bin = (find_nickel_bin)
    let profile_exists = ($profile_path | path exists)
    let profile_check = if not $profile_exists {
        { ok: false, exit_code: 2, reason: $"missing cohort profile ($profile_path)" }
    } else if ($nickel_bin | is-empty) {
        { ok: false, exit_code: 127, reason: "missing_tool:nickel" }
    } else {
        let res = (^$nickel_bin typecheck $profile_path | complete)
        { ok: ($res.exit_code == 0), exit_code: $res.exit_code, reason: ($res.stderr | str trim) }
    }

    {
        schema: "chaoscontrol.fleet-gate.context.v1"
        run_id: $run_id
        run_dir: $run_dir
        repo_root: $repo_root
        candidate_commit: ($manifest.candidate_commit? | default "")
        host: ($manifest.host? | default "aspen2")
        manifest_path: $manifest_path
        manifest_blake3: ($manifest.manifest_blake3? | default "")
        manifest_file_blake3: $manifest_digest
        closure_path: ($manifest.closure_path? | default "")
        profile_path: $profile_path
        profile_check: $profile_check
        seed: (($env.CHAOSCONTROL_SEED? | default "42") | into int)
        vms: (($env.CHAOSCONTROL_VMS? | default "3") | into int)
        rounds: (($env.CHAOSCONTROL_ROUNDS? | default "64") | into int)
        branches: (($env.CHAOSCONTROL_BRANCHES? | default "8") | into int)
        ticks: (($env.CHAOSCONTROL_TICKS? | default "1000") | into int)
        mode: ($env.CHAOSCONTROL_MODE? | default "hybrid" | str trim)
    } | to json | save --force ($run_dir | path join "gate-context.json")

    print $"CHAOSCONTROL_GATE_RUN_DIR=($run_dir)"
    print $"CHAOSCONTROL_PROFILE_OK=($profile_check.ok)"
    if not $profile_check.ok {
        print --stderr $"fail-closed: cohort profile validation failed: ($profile_check.reason)"
        exit 1
    }
}
