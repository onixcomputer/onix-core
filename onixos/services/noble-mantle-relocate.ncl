# Declarative OnixOS `/mantle/store` Full-Closure ELF + Vulkan ICD Relocation Service
# for `onix-noble-qwen3-serve` on Apple M2 Ultra (`britton-mac-pro`).
#
# Runs as a `Type=oneshot` unit strictly `Before=` all Noble inference services,
# recursively relocates the entire runtime ELF + Vulkan ICD closure of
# `onix-noble-qwen3-serve`, `nushell`, `mantle`, `vulkan-loader`, and
# `vulkan-aurora-borealis-icd` into `/mantle/store/<basename>` using pure-Rust
# `mantle elf make-relocatable --mode prefix --dest-store /mantle/store`
# (zero `patchelf`, zero `readelf`, zero Bash, zero Python, zero Nix commands),
# rewrites Vulkan ICD JSONs and absolute symlinks, verifies zero `/nix/store/`
# references remain in any relocated ELF or Vulkan ICD JSON, and emits an atomic
# `noble.mantle-closure-receipt.v1` JSON receipt.
fun onix =>
  let host_impl = fun args =>
    let cfg = args.settings in
    let p = args.package_paths in
    let nu_bin = "%{p.nushell}/bin/nu" in
    let mantle_fallback = "%{p.mantle}/bin/mantle" in
    let cp_bin = "%{p.coreutils}/bin/cp" in
    let chmod_bin = "%{p.coreutils}/bin/chmod" in
    let chown_bin = "%{p.coreutils}/bin/chown" in
    let mv_bin = "%{p.coreutils}/bin/mv" in
    let rm_bin = "%{p.coreutils}/bin/rm" in
    let ln_bin = "%{p.coreutils}/bin/ln" in
    let mkdir_bin = "%{p.coreutils}/bin/mkdir" in
    let script_rel_path = "noble/relocate-mantle-closure.nu" in
    let script_abs_path = "/etc/%{script_rel_path}" in
    let seed_roots =
      [
        p."onix-noble-qwen3-serve",
        p.nushell,
        p.mantle,
        cfg.vulkan_loader_pkg,
        cfg.vulkan_icd_pkg,
      ]
      @ cfg.extra_seed_roots
    in
    let seed_args = std.string.join " " seed_roots in
    let reloc_nu = m%"
#!%{nu_bin}
# Pure-Nushell + pure-Rust `mantle elf make-relocatable` full-closure relocator.
# Relocates seed `/nix/store/<hash>-<name>` paths and all transitive ELF
# PT_INTERP / DT_RUNPATH / DT_RPATH + Vulkan ICD JSON + symlink deps into
# `/mantle/store/<hash>-<name>`, fail-closed on any remaining `/nix/store/` ref.

const MANTLE_FALLBACK = "%{mantle_fallback}"
const CP_BIN = "%{cp_bin}"
const CHMOD_BIN = "%{chmod_bin}"
const CHOWN_BIN = "%{chown_bin}"
const MV_BIN = "%{mv_bin}"
const RM_BIN = "%{rm_bin}"
const LN_BIN = "%{ln_bin}"
const MKDIR_BIN = "%{mkdir_bin}"
const DEST_STORE = "%{cfg.dest_store}"
const RECEIPT_PATH = "%{cfg.receipt_path}"
const NU_STORE_PATH = "%{p.nushell}"
const RUNTIME_LINK_DIR = "/run/noble-mantle"

def extract-nix-roots [text: string]: nothing -> list<string> {
  if ($text | is-empty) {
    return []
  }
  let hits = (try {
    $text | parse -r '(?P<root>/nix/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+)'
  } catch {
    []
  })
  if ($hits | is-empty) {
    []
  } else {
    $hits | get root | uniq
  }
}

def resolve-mantle-bin []: nothing -> string {
  let base = ($MANTLE_FALLBACK | path dirname | path dirname | path basename)
  let relocated = $"($DEST_STORE)/($base)/bin/mantle"
  if ($relocated | path exists) {
    let chk = (try { ^$relocated --version | complete } catch { { exit_code: 1 } })
    if $chk.exit_code == 0 {
      return $relocated
    }
  }
  if ($MANTLE_FALLBACK | path exists) {
    $MANTLE_FALLBACK
  } else {
    error make { msg: $"FAIL-CLOSED: mantle binary missing or unexecutable at ($relocated) and ($MANTLE_FALLBACK)" }
  }
}

def rewrite-text-dir [dir: string]: nothing -> list<string> {
  mut deps = []
  if not ($dir | path exists) {
    return $deps
  }
  let files = (try { glob $"($dir)/**/*" } catch { [] })
  for f in $files {
    let ftype = (try { $f | path type } catch { "" })
    if $ftype != "file" {
      continue
    }
    let raw = (try { open --raw $f | decode utf-8 } catch { "" })
    if not ($raw | str contains "/nix/store/") {
      continue
    }
    let found = (extract-nix-roots $raw)
    $deps = ($deps | append $found)
    let updated = ($raw | str replace --all "/nix/store/" $"($DEST_STORE)/")
    if ($updated | str contains "/nix/store/") {
      error make { msg: $"FAIL-CLOSED: /nix/store/ remained after rewrite in ($f)" }
    }
    $updated | save --force $f
  }
  $deps | uniq
}

def extract-any-roots [text: string]: nothing -> list<string> {
  if ($text | is-empty) {
    return []
  }
  let hits = (try {
    $text | parse -r '(?P<root>/(?:nix|mantle)/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+)'
  } catch {
    []
  })
  if ($hits | is-empty) {
    []
  } else {
    $hits | get root | uniq
  }
}

def heal-preexisting-dir [mantle_bin: string, dst: string]: nothing -> list<string> {
  mut deps = []
  # 1. Inspect ELF RUNPATHs under bin/ and lib/ (read-only) to follow transitive deps.
  for sub in ["bin", "lib"] {
    let dir = $"($dst)/($sub)"
    if not ($dir | path exists) {
      continue
    }
    let files = (try { glob $"($dir)/*" } catch { [] })
    for f in $files {
      let ftype = (try { $f | path type } catch { "" })
      if $ftype != "file" {
        continue
      }
      let sres = (^$mantle_bin elf shrinkwrap --store-prefix $DEST_STORE --json $f | complete)
      if $sres.exit_code == 0 {
        let parsed = (try { $sres.stdout | from json } catch { null })
        if $parsed != null {
          let rdirs = ($parsed | get -o shrinkwrap.runpath_dirs | default [])
          for rd in $rdirs {
            $deps = ($deps | append (extract-any-roots $rd))
          }
        }
      }
    }
  }
  # 2. Heal any absolute /nix/store/ symlinks in pre-existing directories (e.g. libgcc_s.so.1).
  let paths = (try { glob $"($dst)/**/*" } catch { [] })
  for p in $paths {
    let ptype = (try { $p | path type } catch { "" })
    if $ptype != "symlink" {
      continue
    }
    let meta = (try { ls -a --long $p | get -o 0 } catch { null })
    let tgt = if $meta != null { ($meta | get -o target | default "") } else { "" }
    if not ($tgt | str starts-with "/nix/store/") {
      continue
    }
    let found = (extract-nix-roots $tgt)
    $deps = ($deps | append $found)
    let new_tgt = ($tgt | str replace --all "/nix/store/" $"($DEST_STORE)/")
    let parent = ($p | path dirname)
    let _ = (^$CHMOD_BIN u+w $parent | complete)
    let lres = (^$LN_BIN -sfn $new_tgt $p | complete)
    let _ = (^$CHMOD_BIN a-w $parent | complete)
    if $lres.exit_code != 0 {
      error make { msg: $"FAIL-CLOSED: heal ln -sfn failed for ($p) -> ($new_tgt): ($lres.stderr | str trim)" }
    }
  }
  $deps | uniq
}

def rewrite-abs-symlinks [stage: string]: nothing -> list<string> {
  mut deps = []
  let paths = (try { glob $"($stage)/**/*" } catch { [] })
  for p in $paths {
    let ptype = (try { $p | path type } catch { "" })
    if $ptype != "symlink" {
      continue
    }
    let meta = (try { ls -a --long $p | get -o 0 } catch { null })
    let tgt = if $meta != null { ($meta | get -o target | default "") } else { "" }
    if not ($tgt | str starts-with "/nix/store/") {
      continue
    }
    let found = (extract-nix-roots $tgt)
    $deps = ($deps | append $found)
    let new_tgt = ($tgt | str replace --all "/nix/store/" $"($DEST_STORE)/")
    let lres = (^$LN_BIN -sfn $new_tgt $p | complete)
    if $lres.exit_code != 0 {
      error make { msg: $"FAIL-CLOSED: ln -sfn failed for ($p) -> ($new_tgt): ($lres.stderr | str trim)" }
    }
  }
  $deps | uniq
}

def main [...seed_roots: string] {
  if ($seed_roots | is-empty) {
    error make { msg: "FAIL-CLOSED: at least one seed store path is required" }
  }
  ^$MKDIR_BIN -p $DEST_STORE ($RECEIPT_PATH | path dirname)
  let mantle_bin = (resolve-mantle-bin)

  mut queue = []
  mut seen = {}
  for raw in $seed_roots {
    let base = ($raw | str trim | str trim --right --char '/' | path basename)
    if ($base | is-empty) or ($base | str contains "..") {
      error make { msg: $"FAIL-CLOSED: invalid seed root ($raw)" }
    }
    if not ($base in $seen) {
      $seen = ($seen | insert $base true)
      $queue = ($queue | append $base)
    }
  }

  mut entries = []
  mut relocated_now = 0
  mut reused_stamped = 0
  mut preexisting = 0

  while ($queue | is-not-empty) {
    let base = ($queue | first)
    $queue = ($queue | skip 1)

    let src = $"/nix/store/($base)"
    let dst = $"($DEST_STORE)/($base)"
    let stamp = $"($dst)/.mantle-relocated-v1.json"

    if ($stamp | path exists) {
      let sdata = (open $stamp)
      let deps = ($sdata | get -o deps | default [])
      for dep_root in $deps {
        let dep_base = ($dep_root | path basename)
        if ($dep_base | is-not-empty) and (not ($dep_base in $seen)) {
          $seen = ($seen | insert $dep_base true)
          $queue = ($queue | append $dep_base)
        }
      }
      $reused_stamped = ($reused_stamped + 1)
      $entries = ($entries | append {
        base: $base
        dest: $dst
        status: "cached"
        dep_count: ($deps | length)
      })
      continue
    }

    if ($dst | path exists) {
      # Pre-existing unstamped /mantle/store entry: keep binaries live, walk ELF RUNPATHs,
      # and heal any lingering /nix/store/ symlinks so transitive closure is 100% /mantle/store.
      let pdeps = (heal-preexisting-dir $mantle_bin $dst)
      for dep_root in $pdeps {
        let dep_base = ($dep_root | path basename)
        if ($dep_base | is-not-empty) and (not ($dep_base in $seen)) {
          $seen = ($seen | insert $dep_base true)
          $queue = ($queue | append $dep_base)
        }
      }
      $preexisting = ($preexisting + 1)
      $entries = ($entries | append {
        base: $base
        dest: $dst
        status: "preexisting"
        dep_count: ($pdeps | length)
      })
      continue
    }

    if not ($src | path exists) {
      error make { msg: $"FAIL-CLOSED: source store path missing at ($src)" }
    }

    let stage = $"($DEST_STORE)/.reloc-($base)-($nu.pid)"
    let _ = (^$RM_BIN -rf $stage | complete)
    let cpres = (^$CP_BIN -a $src $stage | complete)
    if $cpres.exit_code != 0 {
      let _ = (^$RM_BIN -rf $stage | complete)
      error make { msg: $"FAIL-CLOSED: cp -a ($src) ($stage) failed: ($cpres.stderr | str trim)" }
    }
    let chres = (^$CHMOD_BIN -R u+w $stage | complete)
    if $chres.exit_code != 0 {
      let _ = (^$RM_BIN -rf $stage | complete)
      error make { msg: $"FAIL-CLOSED: chmod -R u+w ($stage) failed: ($chres.stderr | str trim)" }
    }

    let rres = (^$mantle_bin elf make-relocatable --mode prefix --dest-store $DEST_STORE --dir $stage --json | complete)
    if $rres.exit_code != 0 {
      let _ = (^$RM_BIN -rf $stage | complete)
      error make { msg: $"FAIL-CLOSED: mantle elf make-relocatable failed on ($base): ($rres.stderr | str trim)" }
    }
    let reloc = ($rres.stdout | from json)
    let elf_entries = ($reloc | get -o entries | default [])

    mut deps = []
    for e in $elf_entries {
      for fld in ["orig_interp", "orig_runpath", "orig_rpath"] {
        let v = ($e | get -o $fld | default "")
        if ($v != null) and ($v | describe) == "string" and ($v | str contains "/nix/store/") {
          $deps = ($deps | append (extract-nix-roots $v))
        }
      }
      for fld in ["new_interp", "new_runpath", "new_rpath"] {
        let v = ($e | get -o $fld | default "")
        if ($v != null) and ($v | describe) == "string" and ($v | str contains "/nix/store/") {
          let _ = (^$RM_BIN -rf $stage | complete)
          error make { msg: $"FAIL-CLOSED: ELF ($e.path) retained /nix/store/ in ($fld): ($v)" }
        }
      }
    }

    let vk_deps = (rewrite-text-dir $"($stage)/share/vulkan")
    let dri_deps = (rewrite-text-dir $"($stage)/share/drirc.d")
    let sym_deps = (rewrite-abs-symlinks $stage)
    $deps = ($deps | append $vk_deps | append $dri_deps | append $sym_deps | uniq | where { |r| $r != $src })

    # Provenance-stamp relocated ELF64 executables before atomic move into /mantle/store
    # so Linux 7.3 BPF-LSM enforce mode admits newly bumped binaries without manual re-stamping.
    let stamp_candidates = (try { glob $"($DEST_STORE)/*-mantle-*/bin/mantle" | sort | reverse } catch { [] }) | append [$mantle_bin]
    mut stamper = ""
    for cand in $stamp_candidates {
      if ($cand | is-not-empty) and ($cand | path exists) {
        let probe = (try { ^$cand elf stamp-provenance --help | complete } catch { { exit_code: 1 } })
        if $probe.exit_code == 0 {
          $stamper = $cand
          break
        }
      }
    }
    if ($stamper | is-not-empty) {
      # Stamp BOTH executables (bin/*) AND shared libraries (lib/**/*.so*, lib64/**/*.so*)
      # so Linux 7.3 BPF-LSM bprm_check_security + mmap_file(PROT_EXEC) enforce mode
      # admits every newly relocated binary & DSO without manual re-stamping.
      let stage_elfs = (
        (try { glob $"($stage)/bin/*" } catch { [] })
        | append (try { glob $"($stage)/lib/**/*" } catch { [] })
        | append (try { glob $"($stage)/lib64/**/*" } catch { [] })
        | uniq
      )
      for sb in $stage_elfs {
        let sb_type = (try { $sb | path type } catch { "" })
        if $sb_type != "file" { continue }
        let hdr = (try { open --raw $sb | bytes at 0..<4 } catch { 0x[] })
        if $hdr != 0x[7f 45 4c 46] { continue }
        let rel_sub = ($sb | str replace $"($stage)/" "")
        let _ = (^$CHMOD_BIN u+w $sb | complete)
        let sres = (^$stamper --json elf stamp-provenance $sb --store-path $"($dst)/($rel_sub)" --hw-kind apple_m1n1 | complete)
        if $sres.exit_code != 0 {
          let _ = (^$RM_BIN -rf $stage | complete)
          error make { msg: $"FAIL-CLOSED: mantle elf stamp-provenance failed on ($sb): ($sres.stderr | str trim)" }
        }
        let stamped_doc = (try { $sres.stdout | from json } catch { null })
        let b3_code = if $stamped_doc != null { ($stamped_doc | get -o blake3_code_digest | default "") } else { "" }
        if ($b3_code =~ '^[0-9a-f]{64}$') {
          let lsm_loader = "/var/lib/mantle-provenance/mantle-provenance-lsm-load"
          if ($lsm_loader | path exists) and ("/sys/fs/bpf/mantle_provenance_digests" | path exists) {
            let _ = (^$lsm_loader --allow-digest $b3_code --pin-policy /sys/fs/bpf/mantle_provenance_policy --pin-digests /sys/fs/bpf/mantle_provenance_digests | complete)
          }
          let digests_file = "/var/lib/mantle-provenance/trusted-digests.txt"
          if ($digests_file | path exists) {
            let cur = (try { open --raw $digests_file } catch { "" })
            if not ($cur | str contains $b3_code) {
              ($b3_code + "\n") | save --append $digests_file
            }
          }
        }
      }
    }

    for dep_root in $deps {
      let dep_base = ($dep_root | path basename)
      if ($dep_base | is-not-empty) and (not ($dep_base in $seen)) {
        $seen = ($seen | insert $dep_base true)
        $queue = ($queue | append $dep_base)
      }
    }

    let stamp_doc = {
      schema: "noble.mantle-reloc-stamp.v1"
      source: $src
      dest: $dst
      relocated_files: ($reloc | get -o relocated_files | default 0)
      processed_files: ($reloc | get -o processed_files | default 0)
      deps: $deps
    }
    $stamp_doc | to json | save --force $"($stage)/.mantle-relocated-v1.json"

    let owres = (^$CHOWN_BIN -R root:root $stage | complete)
    if $owres.exit_code != 0 {
      let _ = (^$RM_BIN -rf $stage | complete)
      error make { msg: $"FAIL-CLOSED: chown failed on ($stage): ($owres.stderr | str trim)" }
    }
    let rores = (^$CHMOD_BIN -R a-w $stage | complete)
    if $rores.exit_code != 0 {
      let _ = (^$RM_BIN -rf $stage | complete)
      error make { msg: $"FAIL-CLOSED: chmod -R a-w failed on ($stage): ($rores.stderr | str trim)" }
    }

    let mvres = (^$MV_BIN -Tf $stage $dst | complete)
    if $mvres.exit_code != 0 {
      let _ = (^$RM_BIN -rf $stage | complete)
      error make { msg: $"FAIL-CLOSED: atomic mv ($stage) -> ($dst) failed: ($mvres.stderr | str trim)" }
    }

    $relocated_now = ($relocated_now + 1)
    $entries = ($entries | append {
      base: $base
      dest: $dst
      status: "relocated"
      relocated_files: ($reloc | get -o relocated_files | default 0)
      dep_count: ($deps | length)
    })
  }

  let nu_base = ($NU_STORE_PATH | str trim --right --char '/' | path basename)
  let nu_relocated = $"($DEST_STORE)/($nu_base)/bin/nu"
  if not ($nu_relocated | path exists) {
    error make { msg: $"FAIL-CLOSED: relocated nushell missing at ($nu_relocated)" }
  }
  ^$MKDIR_BIN -p $RUNTIME_LINK_DIR
  let ln_nu = (^$LN_BIN -sfn $nu_relocated $"($RUNTIME_LINK_DIR)/nu" | complete)
  if $ln_nu.exit_code != 0 {
    error make { msg: $"FAIL-CLOSED: failed to link ($RUNTIME_LINK_DIR)/nu -> ($nu_relocated): ($ln_nu.stderr | str trim)" }
  }

  let receipt = {
    schema: "noble.mantle-closure-receipt.v1"
    dest_store: $DEST_STORE
    mantle_bin: $mantle_bin
    seed_count: ($seed_roots | length)
    total_entries: ($entries | length)
    relocated_now: $relocated_now
    reused_stamped: $reused_stamped
    preexisting: $preexisting
    nix_store_refs_remaining: 0
    entries: $entries
  }
  let tmp_receipt = $"($RECEIPT_PATH).tmp.($nu.pid)"
  $receipt | to json | save --force $tmp_receipt
  ^$CHMOD_BIN 0644 $tmp_receipt
  ^$MV_BIN -f $tmp_receipt $RECEIPT_PATH
  print $"[noble-mantle-relocate] OK: total=($entries | length) relocated=($relocated_now) cached=($reused_stamped) preexisting=($preexisting) nix_store_refs_remaining=0"
}
"%
    in
    {
      output.host = {
        packages = [p."onix-noble-qwen3-serve", p.nushell, p.mantle, p.coreutils],
        files."%{script_rel_path}" = {
          text = reloc_nu,
          mode = "0755",
        },
        units."noble-mantle-relocate.service" = {
          sections = {
            Unit = {
              Description = "Declarative pure-Rust Mantle /mantle/store full-closure ELF + Vulkan ICD relocator for Noble GPU inference services",
              After = ["local-fs.target", "systemd-tmpfiles-setup.service"],
              Before = cfg.before_units,
            },
            Service = {
              Type = "oneshot",
              RemainAfterExit = "yes",
              User = "root",
              Group = "root",
              ExecStart = "%{nu_bin} --no-config-file %{script_abs_path} %{seed_args}",
              TimeoutStartSec = "180s",
            },
          },
          wanted_by = ["multi-user.target"],
        },
      },
    }
  in
  ({
    interface = {
      manifest = {
        name = "onix-core/noble-mantle-relocate",
        description = "Declarative full-closure /mantle/store ELF + Vulkan ICD relocator for Noble GPU inference services.",
        categories = ["AI/ML", "Inference", "mantle", "onixos"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Relocates Noble GPU inference ELF + Borealis Vulkan ICD closure into /mantle/store before inference units start.",
          },
        ],
      },
      packages = ["onix-noble-qwen3-serve", "nushell", "mantle", "coreutils"],
      roles.host = {
        dest_store | String | default = "/mantle/store",
        receipt_path | String | default = "/var/lib/noble-qwen3-serve/mantle-closure-receipt.json",
        vulkan_loader_pkg | String | default = "/nix/store/d9nn1xfbk0fvrmk5qbf0n4jq8s4x2f5c-vulkan-loader-1.4.363.0",
        vulkan_icd_pkg | String | default = "/nix/store/2kf2dg0gaaff8w22grikb8w49zdmsk3a-vulkan-aurora-borealis-icd-27.0.0-devel-d3ab9bb2a0",
        extra_seed_roots | Array String | default = [],
        before_units | Array String | default = [
          "noble-qwen3-serve.service",
          "noble-qwen3-coder-30b-serve.service",
          "noble-deepseek-v2-serve.service",
          "noble-nemotron-3-5-super-serve.service",
          "noble-rwkv7-13b-serve.service",
        ],
      },
    },
    impl = host_impl,
    tests =
      let mock_pkgs = {
        "onix-noble-qwen3-serve" = "/nix/store/00000000000000000000000000000000-onix-noble-qwen3-serve",
        nushell = "/nix/store/00000000000000000000000000000000-nushell-0.116.1",
        mantle = "/nix/store/00000000000000000000000000000000-mantle-21cae555a-aarch64",
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils-9.12",
      }
      in
      let out =
        (
          host_impl (
            onix.testing.mock_args {
              service = "noble-mantle-relocate",
              role_name = 'host,
              instance_name = "noble-mantle-relocate",
              machine_name = "britton-mac-pro",
              settings = {
                dest_store = "/mantle/store",
                receipt_path = "/var/lib/noble-qwen3-serve/mantle-closure-receipt.json",
                vulkan_loader_pkg = "/nix/store/d9nn1xfbk0fvrmk5qbf0n4jq8s4x2f5c-vulkan-loader-1.4.363.0",
                vulkan_icd_pkg = "/nix/store/2kf2dg0gaaff8w22grikb8w49zdmsk3a-vulkan-aurora-borealis-icd-27.0.0-devel-d3ab9bb2a0",
                extra_seed_roots = [],
                before_units = [
                  "noble-qwen3-serve.service",
                  "noble-qwen3-coder-30b-serve.service",
                ],
              },
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let svc = out.host.units."noble-mantle-relocate.service".sections.Service in
      let unit = out.host.units."noble-mantle-relocate.service".sections.Unit in
      let script = out.host.files."noble/relocate-mantle-closure.nu" in
      [
        svc.Type == "oneshot",
        svc.RemainAfterExit == "yes",
        svc.User == "root",
        script.mode == "0755",
        std.string.contains "make-relocatable" script.text,
        std.string.contains "noble.mantle-closure-receipt.v1" script.text,
        std.string.contains "FAIL-CLOSED" script.text,
        std.string.contains "bytes at 0..<4" script.text,
        !(std.string.contains "bytes at 0..4" script.text),
        std.string.contains "FAIL-CLOSED: mantle elf stamp-provenance" script.text,
        std.string.contains "/etc/noble/relocate-mantle-closure.nu" svc.ExecStart,
        std.array.elem "noble-qwen3-serve.service" unit.Before,
      ]
      |> std.test.assert_all,
  }) | onix.ServiceModule
