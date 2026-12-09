# Node 3 of workflows/fleet-k8s-100x/onixos-gen-verify.ncl
# Audits built OnixOS closure for required systemd units, ESP budget <= 150 MiB, and zero .sh/.py files.

const ESP_BUDGET_BYTES = 157286400 # 150 MiB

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

def main [] {
    let stdin_text = ($in | default "")
    let run_dir = (extract_run_dir $stdin_text)
    let meta = (open ($run_dir | path join "run-meta.json"))
    let build = (open ($run_dir | path join "arm-build.json"))

    let required_units = [
        "iroh-ssh"
        "kiln-fleet"
        "mantle-cas"
        "molten"
        "onixos-boot-commit"
    ]

    let receipt = if ($build.status != "PASS") or ($build.closure_path | is-empty) or (not ($build.closure_path | path exists)) {
        {
            schema: "onixos.gen-verify.arm-closure-audit.v1"
            run_id: $meta.run_id
            candidate_commit: $meta.candidate_commit
            arm: "arm_closure_audit"
            status: "FAIL"
            reason: $"build closure unavailable: ($build.reason)"
            required_units: $required_units
            missing_units: $required_units
            esp_bytes: -1
            esp_budget_bytes: $ESP_BUDGET_BYTES
            esp_within_budget: false
            forbidden_scripts: []
            zero_posix_python: false
        }
    } else {
        let closure = $build.closure_path
        let unit_files = (glob $"($closure)/**/*.service")
        let missing_units = ($required_units | where {|u|
            ($unit_files | where {|f| ($f | path basename) == $"($u).service" } | is-empty)
        })

        let esp_dir = if (not ($build.esp_path | is-empty)) and ($build.esp_path | path exists) {
            $build.esp_path
        } else {
            $closure | path join "boot" "efi"
        }
        let esp_bytes = if ($esp_dir | path exists) {
            let files = (ls $"($esp_dir)/**/*" | where type == "file")
            if ($files | is-empty) { 0 } else { $files | get size | math sum | into int }
        } else {
            0
        }
        let esp_within_budget = ($esp_bytes <= $ESP_BUDGET_BYTES)

        let forbidden_scripts = (glob $"($closure)/**/*.{sh,py}")
        let zero_posix_python = ($forbidden_scripts | is-empty)

        let ok = (($missing_units | is-empty) and $esp_within_budget and $zero_posix_python)
        let status = if $ok { "PASS" } else { "FAIL" }
        let reason = if $ok {
            "ok"
        } else {
            $"missing_units=($missing_units | length) esp_bytes=($esp_bytes) forbidden_scripts=($forbidden_scripts | length)"
        }

        {
            schema: "onixos.gen-verify.arm-closure-audit.v1"
            run_id: $meta.run_id
            candidate_commit: $meta.candidate_commit
            arm: "arm_closure_audit"
            status: $status
            reason: $reason
            required_units: $required_units
            missing_units: $missing_units
            esp_bytes: $esp_bytes
            esp_budget_bytes: $ESP_BUDGET_BYTES
            esp_within_budget: $esp_within_budget
            forbidden_scripts: $forbidden_scripts
            zero_posix_python: $zero_posix_python
        }
    }

    $receipt | to json | save --force ($run_dir | path join "arm-closure-audit.json")

    print $"ONIXOS_GEN_RUN_DIR=($run_dir)"
    print $"ONIXOS_GEN_ARM_AUDIT=($receipt.status)"
}
