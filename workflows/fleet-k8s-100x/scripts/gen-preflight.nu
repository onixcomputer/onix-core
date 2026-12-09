# Node 0 of workflows/fleet-k8s-100x/onixos-gen-verify.ncl
# Preflight, candidate commit binding, and zero-Python/zero-POSIX ratchet.

def resolve_candidate_commit [] {
    let jj_res = (^jj log -r "@" -n 1 --no-graph -T "commit_id" | complete)
    if ($jj_res.exit_code == 0) and (not ($jj_res.stdout | str trim | is-empty)) {
        return ($jj_res.stdout | str trim)
    }
    let git_res = (^git rev-parse HEAD | complete)
    if ($git_res.exit_code == 0) and (not ($git_res.stdout | str trim | is-empty)) {
        return ($git_res.stdout | str trim)
    }
    error make { msg: "fail-closed: unable to resolve candidate commit via jj or git" }
}

def main [] {
    let repo_root = ($env.ONIX_CORE_REPO_ROOT? | default (pwd) | str trim)
    cd $repo_root

    let host = ($env.ONIXOS_GEN_HOST? | default "aspen2" | str trim)
    let inventory = ($env.ONIXOS_INVENTORY? | default "onixos/host/inventory.ncl" | str trim)
    let commit = (resolve_candidate_commit)
    let run_id = $"onixos-gen-(date now | format date '%Y%m%dT%H%M%S%f')-($nu.pid)"
    let base_dir = ($env.ONIXOS_GEN_RUN_BASE? | default ($repo_root | path join "target" "onixos-gen-verify") | str trim)
    let run_dir = ($env.ONIXOS_GEN_RUN_DIR? | default ($base_dir | path join $run_id) | str trim)
    mkdir $run_dir

    # Enforce zero .py/.sh files under workflows/fleet-k8s-100x.
    let forbidden = (glob "workflows/fleet-k8s-100x/**/*.{py,sh}")
    if not ($forbidden | is-empty) {
        error make { msg: $"fail-closed: forbidden Python/POSIX files detected: ($forbidden | to json -r)" }
    }

    if not ($inventory | path exists) {
        error make { msg: $"fail-closed: missing OnixOS inventory ($inventory)" }
    }

    let started_ms = ((date now | into int) // 1000000)
    {
        schema: "onixos.gen-verify.run-meta.v1"
        run_id: $run_id
        candidate_commit: $commit
        host: $host
        inventory: $inventory
        run_dir: $run_dir
        repo_root: $repo_root
        started_epoch_ms: $started_ms
    } | to json | save --force ($run_dir | path join "run-meta.json")

    print $"ONIXOS_GEN_RUN_DIR=($run_dir)"
    print $"ONIXOS_GEN_RUN_ID=($run_id)"
    print $"ONIXOS_GEN_HOST=($host)"
    print "ONIXOS_GEN_PREFLIGHT=PASS"
}
