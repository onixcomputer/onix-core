# Node 1 of workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl
# Runs deterministic hypervisor exploration via `chaoscontrol-explore run` against
# the 3-node OnixOS cohort profile and bound guest kernel/initrd artifacts.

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

def resolve_explore_bin [] {
    let from_env = ($env.CHAOSCONTROL_EXPLORE_BIN? | default "" | str trim)
    if not ($from_env | is-empty) {
        return $from_env
    }
    let from_path = (which chaoscontrol-explore)
    if not ($from_path | is-empty) {
        return ($from_path | first | get path)
    }
    let local_bin = ($env.HOME | path join ".local" "bin" "chaoscontrol-explore")
    if ($local_bin | path exists) {
        return $local_bin
    }
    ""
}

def main [] {
    let stdin_text = ($in | default "")
    let run_dir = (extract_run_dir $stdin_text)
    let ctx = (open ($run_dir | path join "gate-context.json"))
    let explore_out = ($run_dir | path join "explore-output")
    mkdir $explore_out

    let explore_bin = (resolve_explore_bin)
    let kernel_path = ($env.CHAOSCONTROL_KERNEL? | default ($ctx.closure_path | path join "boot" "vmlinux") | str trim)
    let initrd_path = ($env.CHAOSCONTROL_INITRD? | default ($ctx.closure_path | path join "boot" "initrd") | str trim)

    let report = if ($explore_bin | is-empty) {
        {
            schema: "chaoscontrol.fleet-gate.explore-result.v1"
            run_id: $ctx.run_id
            status: "FAIL"
            exit_code: 127
            reason: "missing_tool:chaoscontrol-explore"
            kernel_path: $kernel_path
            initrd_path: $initrd_path
            explore_out: $explore_out
            bug_files: []
        }
    } else if not ($kernel_path | path exists) {
        {
            schema: "chaoscontrol.fleet-gate.explore-result.v1"
            run_id: $ctx.run_id
            status: "artifact_build_required"
            exit_code: 2
            reason: $"guest kernel artifact not materialized at ($kernel_path); set CHAOSCONTROL_KERNEL or build OnixOS guest kernel"
            kernel_path: $kernel_path
            initrd_path: $initrd_path
            explore_out: $explore_out
            bug_files: []
        }
    } else {
        mut args = [
            "run"
            "--kernel", $kernel_path
            "--seed", ($ctx.seed | into string)
            "--vms", ($ctx.vms | into string)
            "--rounds", ($ctx.rounds | into string)
            "--branches", ($ctx.branches | into string)
            "--ticks", ($ctx.ticks | into string)
            "--mode", $ctx.mode
            "--output", $explore_out
        ]
        if (not ($initrd_path | is-empty)) and ($initrd_path | path exists) {
            $args = ($args | append ["--initrd", $initrd_path])
        }

        let res = (^$explore_bin ...$args | complete)
        let bug_files = (glob $"($explore_out)/**/bug_*.json" | sort)
        let status = if ($res.exit_code == 0) and ($bug_files | is-empty) {
            "PASS"
        } else if $res.exit_code == 1 {
            "VIOLATION"
        } else {
            "FAIL"
        }

        $res.stdout | save --force ($run_dir | path join "explore.stdout.log")
        $res.stderr | save --force ($run_dir | path join "explore.stderr.log")

        {
            schema: "chaoscontrol.fleet-gate.explore-result.v1"
            run_id: $ctx.run_id
            status: $status
            exit_code: $res.exit_code
            reason: (if $status == "PASS" { "ok" } else { $res.stderr | str trim })
            kernel_path: $kernel_path
            initrd_path: $initrd_path
            explore_out: $explore_out
            bug_files: $bug_files
        }
    }

    $report | to json | save --force ($run_dir | path join "explore-result.json")

    print $"CHAOSCONTROL_GATE_RUN_DIR=($run_dir)"
    print $"CHAOSCONTROL_EXPLORE_STATUS=($report.status)"
}
