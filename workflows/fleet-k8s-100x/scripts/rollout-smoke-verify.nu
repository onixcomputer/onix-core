# Node 4 of workflows/fleet-k8s-100x/fleet-rollout.ncl
# Runs live post-deploy smoke checks: kiln_machines, Mantle CAS, Molten Raft,
# and Iroh peer RTT (zero-Tailscale path). Emits ROLLOUT_SMOKE_VERDICT=PASS|FAIL.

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

    let max_iroh_rtt_ms = (($env.ROLLOUT_MAX_IROH_RTT_MS? | default "50") | into float)

    # 1. Kiln machines health
    let kiln_res = (^kiln-fleet status --json | complete)
    let kiln_ok = ($kiln_res.exit_code == 0)

    # 2. Mantle CAS verification probe
    let mantle_p = (which mantle)
    let mantle_ok = if ($mantle_p | is-empty) {
        false
    } else {
        let r = (^($mantle_p | first | get path) cas health --host $ctx.host | complete)
        $r.exit_code == 0
    }

    # 3. Molten Raft quorum health
    let molten_p = (which molten)
    let molten_ok = if ($molten_p | is-empty) {
        false
    } else {
        let r = (^($molten_p | first | get path) raft status --host $ctx.host --json | complete)
        $r.exit_code == 0
    }

    # 4. Iroh peer RTT probe (direct/relay over Iroh, zero Tailscale)
    let iroh_p = (which iroh-ssh)
    let iroh_probe = if ($iroh_p | is-empty) {
        { ok: false, rtt_ms: -1.0, reason: "missing_tool:iroh-ssh" }
    } else {
        let start = (date now)
        let r = (^($iroh_p | first | get path) ping $ctx.host | complete)
        let elapsed_ms = (((date now) - $start) / 1ms)
        let ok = (($r.exit_code == 0) and ($elapsed_ms <= $max_iroh_rtt_ms))
        { ok: $ok, rtt_ms: $elapsed_ms, reason: (if $ok { "ok" } else { $r.stderr | str trim }) }
    }

    let all_ok = ($kiln_ok and $mantle_ok and $molten_ok and $iroh_probe.ok)
    let verdict = if $all_ok { "PASS" } else { "FAIL" }

    {
        schema: "onixos.fleet-rollout.smoke.v1"
        run_id: $ctx.run_id
        host: $ctx.host
        checks: {
            kiln_machines: $kiln_ok
            mantle_cas: $mantle_ok
            molten_raft: $molten_ok
            iroh_peer_rtt: $iroh_probe
        }
        max_iroh_rtt_ms: $max_iroh_rtt_ms
        verdict: $verdict
        checked_at: (date now | format date '%Y-%m-%dT%H:%M:%SZ')
    } | to json | save --force ($run_dir | path join "smoke-verify.json")

    print $"FLEET_ROLLOUT_RUN_DIR=($run_dir)"
    print $"ROLLOUT_SMOKE_VERDICT=($verdict)"
}
