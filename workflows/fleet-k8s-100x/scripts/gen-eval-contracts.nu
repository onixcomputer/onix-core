# Node 1 of workflows/fleet-k8s-100x/onixos-gen-verify.ncl
# Evaluates OnixOS Nickel service contracts via `onix check` and `nickel typecheck`.

def extract_run_dir [stdin_text: string] {
    let matches = (
        $stdin_text
        | parse -r 'ONIXOS_GEN_RUN_DIR=(?P<dir>[^\s"\\]+)'
        | get dir
        | uniq
    )
    if ($matches | length) != 1 {
        error make { msg: $"fail-closed: expected 1 unique ONIXOS_GEN_RUN_DIR on stdin, got ($matches | to json -r)" }
    }
    $matches | first
}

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

def main [] {
    let stdin_text = ($in | default "")
    let run_dir = (extract_run_dir $stdin_text)
    let meta = (open ($run_dir | path join "run-meta.json"))
    cd $meta.repo_root

    let nickel_bin = (find_nickel_bin)
    let ncl_files = (
        glob "onixos/**/*.ncl"
        | sort
    )

    mut checks = []
    mut all_ok = true

    if ($nickel_bin | is-empty) {
        $all_ok = false
        $checks = ($checks | append {
            tool: "nickel"
            target: "onixos/**/*.ncl"
            exit_code: 127
            ok: false
            stderr: "missing_tool:nickel"
        })
    } else {
        for file in $ncl_files {
            let res = (^$nickel_bin typecheck $file | complete)
            let ok = ($res.exit_code == 0)
            if not $ok {
                $all_ok = false
            }
            $checks = ($checks | append {
                tool: "nickel typecheck"
                target: $file
                exit_code: $res.exit_code
                ok: $ok
                stderr: ($res.stderr | str trim)
            })
        }
    }

    let onix_bin = ($env.ONIX_BIN? | default "" | str trim)
    let onix_resolved = if not ($onix_bin | is-empty) {
        $onix_bin
    } else {
        let p = (which onix)
        if ($p | is-empty) { "" } else { $p | first | get path }
    }

    let onix_check = if ($onix_resolved | is-empty) {
        {
            tool: "onix check"
            available: false
            exit_code: 127
            ok: false
            note: "onix CLI not installed in PATH; set ONIX_BIN or enter onixos devshell"
        }
    } else {
        let res = (^$onix_resolved check --inventory $meta.inventory | complete)
        let ok = ($res.exit_code == 0)
        if not $ok {
            $all_ok = false
        }
        {
            tool: "onix check"
            available: true
            exit_code: $res.exit_code
            ok: $ok
            note: ($res.stderr | str trim)
        }
    }

    let failed_count = ($checks | where {|c| not $c.ok } | length)
    let status = if ($all_ok and $onix_check.ok) { "PASS" } else { "FAIL" }

    {
        schema: "onixos.gen-verify.arm-contracts.v1"
        run_id: $meta.run_id
        candidate_commit: $meta.candidate_commit
        arm: "arm_contracts"
        status: $status
        nickel_files_checked: ($ncl_files | length)
        failed_nickel_checks: $failed_count
        onix_check: $onix_check
        checks: $checks
    } | to json | save --force ($run_dir | path join "arm-contracts.json")

    print $"ONIXOS_GEN_RUN_DIR=($run_dir)"
    print $"ONIXOS_GEN_ARM_CONTRACTS=($status)"
}
