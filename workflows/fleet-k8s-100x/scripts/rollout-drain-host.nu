# Node 2 of workflows/fleet-k8s-100x/fleet-rollout.ncl
# Drains target host via Kiln DisruptionBudget before activating the new generation.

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

    let kiln_bin = ($env.KILN_FLEET_BIN? | default "kiln-fleet" | str trim)
    let ttl = ($env.ROLLOUT_DRAIN_TTL? | default "30m" | str trim)

    # Check fleet status and drain target host respecting Kiln DisruptionBudget.
    let status_res = (^$kiln_bin status --json | complete)
    if $status_res.exit_code != 0 {
        {
            schema: "onixos.fleet-rollout.drain.v1"
            run_id: $ctx.run_id
            host: $ctx.host
            status: "FAIL"
            reason: $"kiln-fleet status failed: ($status_res.stderr | str trim)"
        } | to json | save --force ($run_dir | path join "drain-host.json")
        error make { msg: $"fail-closed: kiln-fleet unreachable for DisruptionBudget drain: ($status_res.stderr | str trim)" }
    }

    let drain_res = (^$kiln_bin drain $ctx.host --disruption-budget --ttl $ttl | complete)
    let status = if $drain_res.exit_code == 0 { "PASS" } else { "FAIL" }

    {
        schema: "onixos.fleet-rollout.drain.v1"
        run_id: $ctx.run_id
        host: $ctx.host
        ttl: $ttl
        status: $status
        exit_code: $drain_res.exit_code
        stdout: ($drain_res.stdout | str trim)
        stderr: ($drain_res.stderr | str trim)
    } | to json | save --force ($run_dir | path join "drain-host.json")

    if $drain_res.exit_code != 0 {
        error make { msg: $"fail-closed: Kiln DisruptionBudget refused drain for ($ctx.host): ($drain_res.stderr | str trim)" }
    }

    print $"FLEET_ROLLOUT_RUN_DIR=($run_dir)"
    print "FLEET_ROLLOUT_DRAIN=PASS"
}
