# Node 2 of workflows/fleet-k8s-100x/onixos-gen-verify.ncl
# Builds the Mantle-backed OnixOS generation via `onix build <host> --inventory ... --json`.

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
    cd $meta.repo_root

    let onix_env = ($env.ONIX_BIN? | default "" | str trim)
    let onix_bin = if not ($onix_env | is-empty) {
        $onix_env
    } else {
        let p = (which onix)
        if ($p | is-empty) { "" } else { $p | first | get path }
    }

    let build_json_path = ($run_dir | path join "onix-build-output.json")

    let receipt = if ($onix_bin | is-empty) {
        {
            schema: "onixos.gen-verify.arm-build.v1"
            run_id: $meta.run_id
            candidate_commit: $meta.candidate_commit
            arm: "arm_build"
            host: $meta.host
            inventory: $meta.inventory
            status: "FAIL"
            exit_code: 127
            reason: "missing_tool:onix"
            closure_path: ""
            esp_path: ""
            build_json_path: ""
        }
    } else {
        let extra_lib = ($env.ONIXOS_LIB_DIR? | default "" | str trim)
        let extra_modules = ($env.ONIXOS_MODULES_DIR? | default "" | str trim)
        mut args = ["build", $meta.host, "--inventory", $meta.inventory, "--services", "onixos/services", "--json"]
        if not ($extra_lib | is-empty) {
            $args = ($args | append ["--lib", $extra_lib])
        }
        if not ($extra_modules | is-empty) {
            $args = ($args | append ["--services", $extra_modules])
        }

        let res = (^$onix_bin ...$args | complete)
        if $res.exit_code == 0 {
            $res.stdout | save --force $build_json_path
            let parsed = (try { $res.stdout | from json } catch { {} })
            let closure_path = ($parsed.closure_path? | default ($parsed.out_path? | default ($parsed.generation_path? | default "")))
            let esp_path = ($parsed.esp_path? | default ($parsed.boot_esp_path? | default ""))
            let status = if ($closure_path | is-empty) { "FAIL" } else { "PASS" }
            let reason = if ($closure_path | is-empty) { "onix build JSON omitted closure_path/out_path/generation_path" } else { "ok" }
            {
                schema: "onixos.gen-verify.arm-build.v1"
                run_id: $meta.run_id
                candidate_commit: $meta.candidate_commit
                arm: "arm_build"
                host: $meta.host
                inventory: $meta.inventory
                status: $status
                exit_code: $res.exit_code
                reason: $reason
                closure_path: $closure_path
                esp_path: $esp_path
                build_json_path: $build_json_path
            }
        } else {
            {
                schema: "onixos.gen-verify.arm-build.v1"
                run_id: $meta.run_id
                candidate_commit: $meta.candidate_commit
                arm: "arm_build"
                host: $meta.host
                inventory: $meta.inventory
                status: "FAIL"
                exit_code: $res.exit_code
                reason: ($res.stderr | str trim)
                closure_path: ""
                esp_path: ""
                build_json_path: ""
            }
        }
    }

    $receipt | to json | save --force ($run_dir | path join "arm-build.json")

    print $"ONIXOS_GEN_RUN_DIR=($run_dir)"
    print $"ONIXOS_GEN_ARM_BUILD=($receipt.status)"
}
