# Declarative OnixOS service module for Linux 7.3+ eBPF `$ORIGIN` `binfmt_misc`
# (`CONFIG_BINFMT_MISC_BPF`, `struct binfmt_misc_ops` named `mantle_origin`).
#
# Mounts `binfmt_misc` + `bpffs`, registers `mantle_origin.bpf.o` via `struct_ops`
# (using the pure-C libbpf loader or `bpftool struct_ops register`), and registers
# the `B` entry in `/proc/sys/fs/binfmt_misc/register` so ELF64 binaries with
# `PT_INTERP = "$ORIGIN/..."` and `#!$ORIGIN/...` scripts execute directly from
# any store prefix (`/mantle/store`, relocated trees, etc.) with ZERO `patchelf`.
#
# Pure Nickel + pure Nushell activator (zero Python, zero POSIX/sh).
fun onix =>
  let is_clean_abs_path = fun s =>
    std.is_string s
    && std.string.length s > 1
    && std.string.is_match "^/[A-Za-z0-9._/-]+$" s
    && !(std.string.contains ".." s)
  in
  let is_bpf_object_path = fun s =>
    is_clean_abs_path s && std.string.is_match "\\.bpf\\.o$" s
  in
  let is_bpf_pin_path = fun s =>
    is_clean_abs_path s && std.string.is_match "^/sys/fs/bpf/[A-Za-z0-9._-]+$" s
  in
  let is_optional_abs_path = fun s =>
    std.is_string s && (s == "" || is_clean_abs_path s)
  in
  let is_handler_name = fun s =>
    std.is_string s
    && std.string.length s >= 1
    && std.string.length s <= 15
    && std.string.is_match "^[a-z][a-z0-9_]*$" s
  in
  let is_entry_name = fun s =>
    std.is_string s
    && std.string.length s >= 1
    && std.string.length s <= 64
    && std.string.is_match "^[a-zA-Z0-9._-]+$" s
  in
  let is_binfmt_flags = fun s =>
    std.is_string s && std.string.is_match "^[POCFTL]*$" s
  in
  let _validate_settings_impl = fun value =>
    if !(is_handler_name value.handler_name) then
      'Error {
        message = "binfmt-origin-bpf: handler_name '%{value.handler_name}' must be 1..=15 lowercase ASCII chars [a-z][a-z0-9_]* to fit Linux struct binfmt_misc_ops.name[16]",
      }
    else if !(is_entry_name value.entry_name) then
      'Error {
        message = "binfmt-origin-bpf: entry_name '%{value.entry_name}' must be 1..=64 safe chars [a-zA-Z0-9._-]+ without ':' or '/'",
      }
    else if !(is_bpf_object_path value.bpf_object_path) then
      'Error {
        message = "binfmt-origin-bpf: bpf_object_path '%{value.bpf_object_path}' must be a clean absolute path ending in '.bpf.o'",
      }
    else if !(is_bpf_pin_path value.bpf_pin_path) then
      'Error {
        message = "binfmt-origin-bpf: bpf_pin_path '%{value.bpf_pin_path}' must be a clean path directly under '/sys/fs/bpf/'",
      }
    else if !(is_optional_abs_path value.loader_bin) then
      'Error {
        message = "binfmt-origin-bpf: loader_bin '%{value.loader_bin}' must be empty or a clean absolute path",
      }
    else if !(is_optional_abs_path value.bpftool_bin) then
      'Error {
        message = "binfmt-origin-bpf: bpftool_bin '%{value.bpftool_bin}' must be empty or a clean absolute path",
      }
    else if !(is_binfmt_flags value.binfmt_flags) then
      'Error {
        message = "binfmt-origin-bpf: binfmt_flags '%{value.binfmt_flags}' may only contain valid binfmt_misc flags [POCFTL]",
      }
    else
      'Ok
  in
  let HandlerName15 = std.contract.from_predicate is_handler_name in
  let BinfmtEntryName = std.contract.from_predicate is_entry_name in
  let BpfObjectPath = std.contract.from_predicate is_bpf_object_path in
  let BpfPinPath = std.contract.from_predicate is_bpf_pin_path in
  let OptionalAbsPath = std.contract.from_predicate is_optional_abs_path in
  let BinfmtFlags = std.contract.from_predicate is_binfmt_flags in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  let host_impl = fun args =>
    let cfg = args.settings | SettingsConsistent in
    let p = args.package_paths in
    let nu_bin = "%{p.nushell}/bin/nu" in
    let mount_bin = "%{p."util-linux-bin"}/bin/mount" in
    let mountpoint_bin = "%{p."util-linux-bin"}/bin/mountpoint" in
    let activator_rel = "mantle-binfmt/activate-binfmt-origin-bpf.nu" in
    let activator_abs = "/etc/%{activator_rel}" in
    let require_bpf_lit = if cfg.require_bpf then "true" else "false" in
    let activator_script = m%"
#!%{nu_bin}
# Pure-Nushell activator for Linux 7.3+ eBPF $ORIGIN binfmt_misc handler.
# Managed declaratively by OnixOS service `binfmt-origin-bpf`.

const BPF_OBJECT_PATH = "%{cfg.bpf_object_path}"
const BPF_PIN_PATH = "%{cfg.bpf_pin_path}"
const LOADER_BIN = "%{cfg.loader_bin}"
const BPFTOOL_BIN = "%{cfg.bpftool_bin}"
const HANDLER_NAME = "%{cfg.handler_name}"
const ENTRY_NAME = "%{cfg.entry_name}"
const BINFMT_FLAGS = "%{cfg.binfmt_flags}"
const REQUIRE_BPF = %{require_bpf_lit}
const MOUNT_BIN = "%{mount_bin}"
const MOUNTPOINT_BIN = "%{mountpoint_bin}"

def fail-or-noop [reason: string]: nothing -> nothing {
  if $REQUIRE_BPF {
    print -e $"binfmt-origin-bpf: FATAL [require_bpf=true]: ($reason)"
    exit 1
  } else {
    print $"binfmt-origin-bpf: skipping gracefully [require_bpf=false]: ($reason)"
    exit 0
  }
}

def kernel-supports-binfmt-bpf []: nothing -> bool {
  if not ("/sys/kernel/btf/vmlinux" | path exists) {
    return false
  }
  if ("/proc/kallsyms" | path exists) {
    let syms = (try { open --raw /proc/kallsyms } catch { "" })
    if ($syms | str contains "bpf_binprm_set_interp") {
      return true
    }
  }
  false
}

def ensure-mount [fs_type: string, source: string, target: string]: nothing -> nothing {
  let chk = (try { ^$MOUNTPOINT_BIN -q $target | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
  if $chk.exit_code == 0 {
    return
  }
  let mnt = (try { ^$MOUNT_BIN -t $fs_type $source $target | complete } catch { { exit_code: 1, stdout: "", stderr: "mount invocation failed" } })
  if $mnt.exit_code != 0 {
    fail-or-noop $"failed to mount ($fs_type) at ($target): ($mnt.stderr | str trim)"
  }
}

def resolve-bpftool []: nothing -> string {
  if ($BPFTOOL_BIN | is-not-empty) and ($BPFTOOL_BIN | path exists) {
    return $BPFTOOL_BIN
  }
  let on_path = (which bpftool | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    return $on_path
  }
  ""
}

def register-struct-ops [reload: bool]: nothing -> nothing {
  if (not $reload) and ($BPF_PIN_PATH | path exists) {
    print $"binfmt-origin-bpf: struct_ops link already pinned at ($BPF_PIN_PATH)"
    return
  }
  if not ($BPF_OBJECT_PATH | path exists) {
    fail-or-noop $"BPF object not staged at ($BPF_OBJECT_PATH)"
  }

  if ($LOADER_BIN | is-not-empty) and ($LOADER_BIN | path exists) {
    let res = (try { ^$LOADER_BIN $BPF_OBJECT_PATH $BPF_PIN_PATH | complete } catch { { exit_code: 1, stdout: "", stderr: "loader execution failed" } })
    if $res.exit_code != 0 {
      fail-or-noop $"($LOADER_BIN) failed to register ($BPF_OBJECT_PATH): ($res.stderr | str trim)"
    }
    print ($res.stdout | str trim)
    return
  }

  let bpftool = (resolve-bpftool)
  if ($bpftool | is-empty) {
    fail-or-noop $"neither loader ($LOADER_BIN) nor bpftool found to register ($BPF_OBJECT_PATH)"
  }

  if ($BPF_PIN_PATH | path exists) {
    rm -f $BPF_PIN_PATH
  }
  let res = (try { ^$bpftool struct_ops register $BPF_OBJECT_PATH $BPF_PIN_PATH | complete } catch { { exit_code: 1, stdout: "", stderr: "bpftool execution failed" } })
  if $res.exit_code != 0 {
    fail-or-noop $"bpftool struct_ops register failed: ($res.stderr | str trim)"
  }
  print $"binfmt-origin-bpf: registered ($BPF_OBJECT_PATH) via bpftool at ($BPF_PIN_PATH)"
}

def register-binfmt-entry [reload: bool]: nothing -> nothing {
  let entry_path = $"/proc/sys/fs/binfmt_misc/($ENTRY_NAME)"
  let reg_path = "/proc/sys/fs/binfmt_misc/register"

  if not ($reg_path | path exists) {
    fail-or-noop $"binfmt_misc register interface missing at ($reg_path)"
  }

  if ($entry_path | path exists) {
    let existing = (try { open --raw $entry_path } catch { "" })
    if (not $reload) and ($existing | str contains "enabled") and ($existing | str contains $"bpf ($HANDLER_NAME)") {
      print $"binfmt-origin-bpf: binfmt_misc entry ($ENTRY_NAME) already active for bpf ($HANDLER_NAME)"
      return
    }
    try { "-1\n" | save -f $entry_path } catch { }
  }

  # Linux 7.3+ binfmt_misc B-type entries set BPF_BINPRM_LOADER dynamically in
  # load() via bpf_binprm_set_flags(), so static flags like :L are rejected by
  # the kernel; attempt configured flags first and fall back cleanly to empty
  # flags when a static flag is rejected on a B entry.
  let rule_primary = $":($ENTRY_NAME):B::::($HANDLER_NAME):($BINFMT_FLAGS)\n"
  let reg_ok = (try {
    $rule_primary | save -f $reg_path
    true
  } catch {
    false
  })

  if not $reg_ok {
    if ($BINFMT_FLAGS | is-not-empty) {
      let rule_fallback = $":($ENTRY_NAME):B::::($HANDLER_NAME):\n"
      let fb_ok = (try {
        $rule_fallback | save -f $reg_path
        true
      } catch {
        false
      })
      if not $fb_ok {
        fail-or-noop $"kernel rejected binfmt_misc registration for ($ENTRY_NAME) [both primary and fallback]"
      }
      print $"binfmt-origin-bpf: kernel rejected static flags '($BINFMT_FLAGS)' on B-entry; registered ($ENTRY_NAME) with dynamic BPF_BINPRM_LOADER"
    } else {
      fail-or-noop $"kernel rejected binfmt_misc registration rule ($rule_primary | str trim)"
    }
  }

  if not ($entry_path | path exists) {
    fail-or-noop $"binfmt_misc entry ($entry_path) absent after registration"
  }
  let status_raw = (try { open --raw $entry_path } catch { "" })
  if (not ($status_raw | str contains "enabled")) or (not ($status_raw | str contains $"bpf ($HANDLER_NAME)")) {
    fail-or-noop $"binfmt_misc entry ($entry_path) did not verify active: ($status_raw | str trim)"
  }
  print $"binfmt-origin-bpf: verified active ($entry_path) -> bpf ($HANDLER_NAME)"
}

def main [
  --reload # Force re-pinning struct_ops link and re-registering binfmt_misc entry
]: nothing -> nothing {
  if not (kernel-supports-binfmt-bpf) {
    fail-or-noop "kernel lacks CONFIG_BINFMT_MISC_BPF (bpf_binprm_set_interp or /sys/kernel/btf/vmlinux absent)"
  }

  ensure-mount "bpf" "bpffs" "/sys/fs/bpf"
  ensure-mount "binfmt_misc" "binfmt_misc" "/proc/sys/fs/binfmt_misc"
  register-struct-ops $reload
  register-binfmt-entry $reload
}
"% in
    {
      output.host = {
        packages = [p.nushell, p."util-linux-bin"],
        tmpfiles = [
          "d /var/lib/mantle-binfmt 0755 root root -",
        ],
        files."%{activator_rel}" = {
          text = activator_script,
          mode = "0755",
        },
        units."binfmt-origin-bpf.service" = {
          sections = {
            Unit = {
              Description = "Linux 7.3+ eBPF $ORIGIN binfmt_misc struct_ops handler (%{cfg.handler_name})",
              DefaultDependencies = "no",
              After = ["local-fs.target", "systemd-tmpfiles-setup.service"],
              Before = ["basic.target", "multi-user.target"],
            },
            Service = {
              Type = "oneshot",
              RemainAfterExit = "yes",
              ExecStart = "%{nu_bin} --no-config-file %{activator_abs}",
              ExecReload = "%{nu_bin} --no-config-file %{activator_abs} --reload",
              TimeoutStartSec = "30s",
            },
          },
          wanted_by = ["sysinit.target", "multi-user.target"],
        },
      },
    }
  in
  ({
    interface = {
      manifest = {
        name = "onix-core/binfmt-origin-bpf",
        description = "Declarative Linux 7.3+ eBPF $ORIGIN binfmt_misc struct_ops loader and activator for relocatable ELF64 and shebang execution without patchelf.",
        categories = ["system", "runtime", "ebpf"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Requires Linux kernel CONFIG_BINFMT_MISC_BPF and bpffs/binfmt_misc mounts.",
          },
        ],
      },
      packages = ["nushell", "util-linux-bin=util-linux.bin"],
      roles.host = {
        bpf_object_path | BpfObjectPath | default = "/var/lib/mantle-binfmt/mantle_origin.bpf.o",
        bpf_pin_path | BpfPinPath | default = "/sys/fs/bpf/mantle_origin",
        loader_bin | OptionalAbsPath | default = "/var/lib/mantle-binfmt/mantle-origin-load",
        bpftool_bin | OptionalAbsPath | default = "",
        handler_name | HandlerName15 | default = "mantle_origin",
        entry_name | BinfmtEntryName | default = "mantle-origin",
        binfmt_flags | BinfmtFlags | default = "",
        require_bpf | Bool | default = false,
      },
    },
    impl = host_impl,
    tests =
      let mock_pkgs = {
        nushell = "/nix/store/00000000000000000000000000000000-nushell-0.116.1",
        "util-linux-bin" = "/nix/store/00000000000000000000000000000000-util-linux-2.42.4-bin",
      }
      in
      let base_settings = {
        bpf_object_path | default = "/var/lib/mantle-binfmt/mantle_origin.bpf.o",
        bpf_pin_path | default = "/sys/fs/bpf/mantle_origin",
        loader_bin | default = "/var/lib/mantle-binfmt/mantle-origin-load",
        bpftool_bin | default = "",
        handler_name | default = "mantle_origin",
        entry_name | default = "mantle-origin",
        binfmt_flags | default = "",
        require_bpf | default = false,
      }
      in
      let out_graceful =
        (
          host_impl (
            onix.testing.mock_args {
              service = "binfmt-origin-bpf",
              role_name = 'host,
              instance_name = "binfmt-origin-bpf",
              machine_name = "aspen2",
              settings = base_settings,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let out_strict =
        (
          host_impl (
            onix.testing.mock_args {
              service = "binfmt-origin-bpf",
              role_name = 'host,
              instance_name = "binfmt-origin-bpf",
              machine_name = "aspen2",
              settings = base_settings & { require_bpf = true, binfmt_flags = "L" },
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let svc = out_graceful.host.units."binfmt-origin-bpf.service".sections.Service in
      let act = out_graceful.host.files."mantle-binfmt/activate-binfmt-origin-bpf.nu" in
      let act_strict = out_strict.host.files."mantle-binfmt/activate-binfmt-origin-bpf.nu" in
      [
        svc.Type == "oneshot",
        svc.RemainAfterExit == "yes",
        std.string.contains "/etc/mantle-binfmt/activate-binfmt-origin-bpf.nu" svc.ExecStart,
        std.string.contains "--reload" svc.ExecReload,
        act.mode == "0755",
        std.string.contains "const REQUIRE_BPF = false" act.text,
        std.string.contains "const HANDLER_NAME = \"mantle_origin\"" act.text,
        std.string.contains "const ENTRY_NAME = \"mantle-origin\"" act.text,
        std.string.contains "/proc/sys/fs/binfmt_misc/register" act.text,
        std.string.contains "bpf_binprm_set_interp" act.text,
        std.string.contains "struct_ops register" act.text,
        std.string.contains "const REQUIRE_BPF = true" act_strict.text,
        std.string.contains "const BINFMT_FLAGS = \"L\"" act_strict.text,
        std.array.elem "d /var/lib/mantle-binfmt 0755 root root -" out_graceful.host.tmpfiles,
        # Negative compile-time contract checks
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { handler_name = "this_name_is_16c" }))
          "1..=15",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { entry_name = "bad:entry" }))
          "entry_name",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { bpf_object_path = "/var/lib/mantle-binfmt/not_bpf.o" }))
          ".bpf.o",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { bpf_pin_path = "/tmp/mantle_origin" }))
          "/sys/fs/bpf/",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { binfmt_flags = "Z" }))
          "binfmt_flags",
      ]
      |> std.test.assert_all,
  }) | onix.ServiceModule
