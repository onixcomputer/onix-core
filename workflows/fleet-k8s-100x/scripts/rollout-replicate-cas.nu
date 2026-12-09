# Node 1 of workflows/fleet-k8s-100x/fleet-rollout.ncl
# Replicates the verified OnixOS generation closure to the target host via
# Mantle CAS over Iroh and verifies BLAKE3 integrity.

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

    let mantle_env = ($env.MANTLE_BIN? | default "" | str trim)
    let mantle_bin = if not ($mantle_env | is-empty) {
        $mantle_env
    } else {
        let p = (which mantle)
        if ($p | is-empty) { "" } else { $p | first | get path }
    }

    let iroh_endpoint = ($env.MANTLE_IROH_ENDPOINT? | default $"iroh://($ctx.host)" | str trim)

    if ($mantle_bin | is-empty) {
        {
            schema: "onixos.fleet-rollout.cas-replicate.v1"
            run_id: $ctx.run_id
            host: $ctx.host
            status: "FAIL"
            reason: "missing_tool:mantle"
            endpoint: $iroh_endpoint
        } | to json | save --force ($run_dir | path join "cas-replicate.json")
        error make { msg: "fail-closed: missing mantle binary for Mantle CAS over Iroh replication" }
    }

    let res = (^$mantle_bin cas push --to $iroh_endpoint --path $ctx.closure_path --verify-blake3 | complete)
    let status = if $res.exit_code == 0 { "PASS" } else { "FAIL" }

    {
        schema: "onixos.fleet-rollout.cas-replicate.v1"
        run_id: $ctx.run_id
        host: $ctx.host
        closure_path: $ctx.closure_path
        manifest_blake3: $ctx.gen_manifest_blake3
        endpoint: $iroh_endpoint
        status: $status
        exit_code: $res.exit_code
        stderr: ($res.stderr | str trim)
    } | to json | save --force ($run_dir | path join "cas-replicate.json")

    if $res.exit_code != 0 {
        error make { msg: $"fail-closed: Mantle CAS over Iroh replication failed: ($res.stderr | str trim)" }
    }

    print $"FLEET_ROLLOUT_RUN_DIR=($run_dir)"
    print "FLEET_ROLLOUT_CAS_REPLICATE=PASS"
}
