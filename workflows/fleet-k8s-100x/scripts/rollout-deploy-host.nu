# Node 3 of workflows/fleet-k8s-100x/fleet-rollout.ncl
# Deploys the verified OnixOS generation to the target host via `onix deploy`
# with `remote_ack` and records the previous generation for automatic rollback.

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

def main [] {
    let stdin_text = ($in | default "")
    let run_dir = (extract_run_dir $stdin_text)
    let ctx = (open ($run_dir | path join "rollout-context.json"))
    cd $ctx.repo_root

    let onix_env = ($env.ONIX_BIN? | default "" | str trim)
    let onix_bin = if not ($onix_env | is-empty) {
        $onix_env
    } else {
        let p = (which onix)
        if ($p | is-empty) { "" } else { $p | first | get path }
    }

    if ($onix_bin | is-empty) {
        {
            schema: "onixos.fleet-rollout.deploy.v1"
            run_id: $ctx.run_id
            host: $ctx.host
            status: "FAIL"
            reason: "missing_tool:onix"
            previous_generation: ""
        } | to json | save --force ($run_dir | path join "deploy-host.json")
        error make { msg: "fail-closed: missing onix binary for remote_ack deploy" }
    }

    let deploy_res = (^$onix_bin deploy $ctx.host --inventory $ctx.inventory --remote-ack --json | complete)
    let parsed = (try { $deploy_res.stdout | from json } catch { {} })
    let prev_gen = ($parsed.previous_generation? | default ($env.PREV_GEN? | default ""))
    let active_gen = ($parsed.generation? | default "")
    let status = if $deploy_res.exit_code == 0 { "PASS" } else { "FAIL" }

    {
        schema: "onixos.fleet-rollout.deploy.v1"
        run_id: $ctx.run_id
        host: $ctx.host
        inventory: $ctx.inventory
        remote_ack: true
        previous_generation: $prev_gen
        active_generation: $active_gen
        status: $status
        exit_code: $deploy_res.exit_code
        stderr: ($deploy_res.stderr | str trim)
    } | to json | save --force ($run_dir | path join "deploy-host.json")

    if $deploy_res.exit_code != 0 {
        error make { msg: $"fail-closed: onix deploy (remote_ack) failed on ($ctx.host): ($deploy_res.stderr | str trim)" }
    }

    print $"FLEET_ROLLOUT_RUN_DIR=($run_dir)"
    print "FLEET_ROLLOUT_DEPLOY=PASS"
}
