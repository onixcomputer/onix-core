#!/usr/bin/env nu
# Pure-Nushell `/nix/store` -> `/mantle/store` ELF Closure Relocation Tool.
#
# Discovers direct runtime `/nix/store/<32-hash>-<name>` shared-library closure
# dependencies recursively via `readelf -l -d`, copies each entry cleanly into
# `<dest-store>/<basename>` (idempotent when already present and verified),
# rewrites every `/nix/store/` reference in `PT_INTERP`, `DT_RUNPATH`, and
# `DT_RPATH` to `<dest-store>/` using `patchelf`, fails closed if ANY ELF still
# retains a `/nix/store/` reference, computes a deterministic BLAKE3 digest per
# relocated entry, optionally adopts into Mantle's local store (`--adopt`), and
# atomically writes an `onixos.mantle-store-relocation.v1` JSON manifest.
#
# Zero Python, zero Bash/POSIX shell scripts, ZERO Nix commands.

def normalize-abs-path [raw: string, flag_name: string]: nothing -> string {
  let trimmed = ($raw | str trim)
  if ($trimmed | is-empty) {
    error make { msg: $"($flag_name) must be a non-empty absolute path" }
  }
  if not ($trimmed | str starts-with "/") {
    error make { msg: $"($flag_name) must be an absolute path: ($trimmed)" }
  }
  if ($trimmed | str contains "..") {
    error make { msg: $"($flag_name) must not contain '..': ($trimmed)" }
  }
  let cleaned = ($trimmed | str trim --right --char '/')
  if ($cleaned | is-empty) {
    error make { msg: $"($flag_name) cannot be '/': ($trimmed)" }
  }
  $cleaned
}

def extract-nix-store-root [path_str: string]: nothing -> string {
  let trimmed = ($path_str | str trim)
  let m = ($trimmed | parse -r '^(?P<root>/nix/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+)')
  if ($m | is-not-empty) {
    $m.0.root
  } else {
    ""
  }
}

def extract-all-nix-store-roots [text: string]: nothing -> list<string> {
  if ($text | is-empty) {
    return []
  }
  $text
  | split row ":"
  | each { |seg| extract-nix-store-root ($seg | str trim) }
  | where { |r| $r | is-not-empty }
  | uniq
}

def find-tool [name: string, explicit: string, store_patterns: list<string>]: nothing -> string {
  if ($explicit | str trim | is-not-empty) {
    let p = ($explicit | str trim | path expand)
    if ($p | path exists) {
      return $p
    }
    error make { msg: $"explicit --($name) path does not exist: ($p)" }
  }
  let on_path = (which $name | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    return $on_path
  }
  let sw_bin = $"/run/current-system/sw/bin/($name)"
  if ($sw_bin | path exists) {
    return $sw_bin
  }
  for pat in $store_patterns {
    let hits = (try { glob $pat | sort } catch { [] })
    if ($hits | is-not-empty) {
      return ($hits | last)
    }
  }
  error make { msg: $"required tool '($name)' not found on PATH or store; pass --($name) <path>" }
  ""
}

def find-optional-mantle [explicit: string]: nothing -> string {
  if ($explicit | str trim | is-not-empty) {
    let p = ($explicit | str trim | path expand)
    if ($p | path exists) {
      return $p
    }
    return ""
  }
  let env_bin = ($env.MANTLE_BIN? | default "" | str trim)
  if ($env_bin | is-not-empty) and ($env_bin | path exists) {
    return $env_bin
  }
  let on_path = (which mantle | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    return $on_path
  }
  let sw_bin = "/run/current-system/sw/bin/mantle"
  if ($sw_bin | path exists) {
    return $sw_bin
  }
  for pat in ["/mantle/store/*-mantle-*/bin/mantle", "/nix/store/*-mantle-*/bin/mantle"] {
    let hits = (try { glob $pat | sort } catch { [] })
    if ($hits | is-not-empty) {
      return ($hits | last)
    }
  }
  ""
}

def walk-tree [root: string]: nothing -> record<dirs: list<string>, files: list<string>, symlinks: list<record<path: string, target: string>>> {
  let root_type = (try { $root | path type } catch { "" })
  if $root_type == "file" {
    return {
      dirs: []
      files: [$root]
      symlinks: []
    }
  }
  if $root_type == "symlink" {
    let meta = (try { ls -a --long $root | get -o 0 } catch { null })
    let tgt = if $meta != null { ($meta | get -o target | default "") } else { "" }
    return {
      dirs: []
      files: []
      symlinks: [{ path: $root, target: $tgt }]
    }
  }
  if $root_type != "dir" {
    return {
      dirs: []
      files: []
      symlinks: []
    }
  }

  mut dirs = [$root]
  mut files = []
  mut symlinks = []
  mut queue = [$root]

  while ($queue | is-not-empty) {
    let cur = ($queue | first)
    $queue = ($queue | skip 1)
    let children = (try { ls -a --long $cur } catch { [] })
    for child in $children {
      let ctype = ($child | get -o type | default "")
      let cname = ($child | get -o name | default "")
      if ($cname | is-empty) {
        continue
      }
      if $ctype == "dir" {
        $dirs = ($dirs | append $cname)
        $queue = ($queue | append $cname)
      } else if $ctype == "file" {
        $files = ($files | append $cname)
      } else if $ctype == "symlink" {
        let tgt = ($child | get -o target | default "")
        $symlinks = ($symlinks | append { path: $cname, target: $tgt })
      }
    }
  }

  {
    dirs: ($dirs | sort)
    files: ($files | sort)
    symlinks: ($symlinks | sort-by path)
  }
}

def is-elf-file [file_path: string]: nothing -> bool {
  try {
    (open --raw $file_path | bytes at 0..<4) == 0x[7f 45 4c 46]
  } catch {
    false
  }
}

def inspect-elf [readelf_bin: string, elf_path: string]: nothing -> record<interp: string, runpath: string, rpath: string, needed: list<string>, nix_refs: list<string>> {
  let res = (^$readelf_bin -l -d $elf_path | complete)
  if $res.exit_code != 0 {
    error make { msg: $"readelf -l -d failed on ($elf_path): ($res.stderr | str trim)" }
  }
  let raw_lines = ($res.stdout | lines)
  mut interp = ""
  mut runpath = ""
  mut rpath = ""
  mut needed = []

  for line in $raw_lines {
    if ($line | str contains "Requesting program interpreter:") {
      let m = ($line | parse -r '\[Requesting program interpreter:\s*(?P<val>[^\]]+)\]')
      if ($m | is-not-empty) {
        $interp = ($m.0.val | str trim)
      }
    } else if ($line | str contains "(RUNPATH)") {
      let m = ($line | parse -r 'Library runpath:\s*\[(?P<val>[^\]]*)\]')
      if ($m | is-not-empty) {
        $runpath = ($m.0.val | str trim)
      }
    } else if ($line | str contains "(RPATH)") {
      let m = ($line | parse -r 'Library rpath:\s*\[(?P<val>[^\]]*)\]')
      if ($m | is-not-empty) {
        $rpath = ($m.0.val | str trim)
      }
    } else if ($line | str contains "(NEEDED)") {
      let m = ($line | parse -r 'Shared library:\s*\[(?P<val>[^\]]+)\]')
      if ($m | is-not-empty) {
        $needed = ($needed | append ($m.0.val | str trim))
      }
    }
  }

  mut nix_refs = []
  if ($interp | str contains "/nix/store/") {
    $nix_refs = ($nix_refs | append $"PT_INTERP:($interp)")
  }
  if ($runpath | str contains "/nix/store/") {
    for seg in ($runpath | split row ":") {
      if ($seg | str contains "/nix/store/") {
        $nix_refs = ($nix_refs | append $"DT_RUNPATH:($seg)")
      }
    }
  }
  if ($rpath | str contains "/nix/store/") {
    for seg in ($rpath | split row ":") {
      if ($seg | str contains "/nix/store/") {
        $nix_refs = ($nix_refs | append $"DT_RPATH:($seg)")
      }
    }
  }

  {
    interp: $interp
    runpath: $runpath
    rpath: $rpath
    needed: $needed
    nix_refs: $nix_refs
  }
}

def rewrite-store-colon-list [colon_list: string, dest_prefix: string]: nothing -> string {
  $colon_list
  | split row ":"
  | where { |seg| ($seg | str trim | is-not-empty) }
  | each { |seg| $seg | str replace --all "/nix/store/" $dest_prefix }
  | uniq
  | str join ":"
}

def discover-closure [readelf_bin: string, initial_roots: list<string>]: nothing -> list<string> {
  mut queue = $initial_roots
  mut visited = []

  while ($queue | is-not-empty) {
    let cur = ($queue | first)
    $queue = ($queue | skip 1)
    if ($cur in $visited) {
      continue
    }
    if not ($cur | path exists) {
      error make { msg: $"store path does not exist during closure discovery: ($cur)" }
    }
    $visited = ($visited | append $cur)

    let tree = (walk-tree $cur)
    for f in $tree.files {
      if not (is-elf-file $f) {
        continue
      }
      let info = (inspect-elf $readelf_bin $f)
      mut dep_roots = []
      let interp_root = (extract-nix-store-root $info.interp)
      if ($interp_root | is-not-empty) {
        $dep_roots = ($dep_roots | append $interp_root)
      }
      $dep_roots = ($dep_roots | append (extract-all-nix-store-roots $info.runpath))
      $dep_roots = ($dep_roots | append (extract-all-nix-store-roots $info.rpath))
      for n in $info.needed {
        let nr = (extract-nix-store-root $n)
        if ($nr | is-not-empty) {
          $dep_roots = ($dep_roots | append $nr)
        }
      }
      for dep in ($dep_roots | uniq) {
        if ($dep | path exists) and (not ($dep in $visited)) and (not ($dep in $queue)) {
          $queue = ($queue | append $dep)
        }
      }
    }
  }

  $visited | sort
}

def verify-entry-zero-nix [readelf_bin: string, entry_path: string]: nothing -> record<elf_count: int, nix_refs_remaining: int, offending: list<string>> {
  let tree = (walk-tree $entry_path)
  mut elf_count = 0
  mut offending = []

  for f in $tree.files {
    if not (is-elf-file $f) {
      continue
    }
    $elf_count = $elf_count + 1
    let info = (inspect-elf $readelf_bin $f)
    if ($info.nix_refs | is-not-empty) {
      for r in $info.nix_refs {
        $offending = ($offending | append $"($f) -> ($r)")
      }
    }
  }

  {
    elf_count: $elf_count
    nix_refs_remaining: ($offending | length)
    offending: $offending
  }
}

def patch-entry-elves [
  patchelf_bin: string
  readelf_bin: string
  stage_path: string
  dest_prefix: string
]: nothing -> record<elf_count: int, patched_count: int> {
  let tree = (walk-tree $stage_path)
  mut elf_count = 0
  mut patched_count = 0

  for f in $tree.files {
    if not (is-elf-file $f) {
      continue
    }
    $elf_count = $elf_count + 1
    let info = (inspect-elf $readelf_bin $f)
    mut did_patch = false

    if ($info.interp | is-not-empty) and ($info.interp | str contains "/nix/store/") {
      let new_interp = ($info.interp | str replace --all "/nix/store/" $dest_prefix)
      let res = (^$patchelf_bin --set-interpreter $new_interp $f | complete)
      if $res.exit_code != 0 {
        error make { msg: $"patchelf --set-interpreter failed on ($f): ($res.stderr | str trim)" }
      }
      $did_patch = true
    }

    let has_runpath_nix = (($info.runpath | is-not-empty) and ($info.runpath | str contains "/nix/store/"))
    let has_rpath_nix = (($info.rpath | is-not-empty) and ($info.rpath | str contains "/nix/store/"))

    if $has_runpath_nix and $has_rpath_nix {
      let combined = (rewrite-store-colon-list $"($info.runpath):($info.rpath)" $dest_prefix)
      let res = (^$patchelf_bin --set-rpath $combined $f | complete)
      if $res.exit_code != 0 {
        error make { msg: $"patchelf --set-rpath failed on ($f): ($res.stderr | str trim)" }
      }
      $did_patch = true
    } else if $has_runpath_nix {
      let new_rp = (rewrite-store-colon-list $info.runpath $dest_prefix)
      let res = (^$patchelf_bin --set-rpath $new_rp $f | complete)
      if $res.exit_code != 0 {
        error make { msg: $"patchelf --set-rpath failed on ($f): ($res.stderr | str trim)" }
      }
      $did_patch = true
    } else if $has_rpath_nix {
      let new_rp = (rewrite-store-colon-list $info.rpath $dest_prefix)
      let res = (^$patchelf_bin --force-rpath --set-rpath $new_rp $f | complete)
      if $res.exit_code != 0 {
        error make { msg: $"patchelf --force-rpath --set-rpath failed on ($f): ($res.stderr | str trim)" }
      }
      $did_patch = true
    }

    if $did_patch {
      $patched_count = $patched_count + 1
    }
  }

  {
    elf_count: $elf_count
    patched_count: $patched_count
  }
}

def finalize-entry-permissions [chmod_bin: string, stage_path: string]: nothing -> nothing {
  let tree = (walk-tree $stage_path)
  # Regular files become read-only (0555 if executable, 0444 otherwise); directories become 0755.
  for f in $tree.files {
    let res = (^$chmod_bin a+r,a-w $f | complete)
    if $res.exit_code != 0 {
      error make { msg: $"chmod failed on file ($f): ($res.stderr | str trim)" }
    }
  }
  for d in $tree.dirs {
    let res = (^$chmod_bin 0755 $d | complete)
    if $res.exit_code != 0 {
      error make { msg: $"chmod failed on dir ($d): ($res.stderr | str trim)" }
    }
  }
}

def compute-entry-blake3 [b3sum_bin: string, entry_path: string]: nothing -> string {
  let entry_type = (try { $entry_path | path type } catch { "" })
  if $entry_type == "file" {
    let res = (^$b3sum_bin --no-names $entry_path | complete)
    if $res.exit_code != 0 {
      error make { msg: $"b3sum failed on ($entry_path): ($res.stderr | str trim)" }
    }
    return ($res.stdout | str trim)
  }

  let tree = (walk-tree $entry_path)
  let prefix = $"($entry_path)/"
  mut manifest_lines = []

  for d in $tree.dirs {
    let rel = if $d == $entry_path { "." } else { $d | str replace $prefix "" }
    $manifest_lines = ($manifest_lines | append $"dir\t($rel)")
  }
  for f in $tree.files {
    let rel = ($f | str replace $prefix "")
    let h_res = (^$b3sum_bin --no-names $f | complete)
    if $h_res.exit_code != 0 {
      error make { msg: $"b3sum failed on ($f): ($h_res.stderr | str trim)" }
    }
    $manifest_lines = ($manifest_lines | append $"file\t($rel)\t($h_res.stdout | str trim)")
  }
  for s in $tree.symlinks {
    let rel = ($s.path | str replace $prefix "")
    $manifest_lines = ($manifest_lines | append $"symlink\t($rel)\t($s.target)")
  }

  let payload = (($manifest_lines | sort | str join "\n") + "\n")
  let res = ($payload | ^$b3sum_bin --no-names - | complete)
  if $res.exit_code != 0 {
    error make { msg: $"b3sum stdin digest failed for ($entry_path): ($res.stderr | str trim)" }
  }
  $res.stdout | str trim
}

def write-atomic-json [dest: string, content: string]: nothing -> nothing {
  let parent = ($dest | path dirname)
  mkdir $parent
  let base = ($dest | path basename)
  let tmp = ($parent | path join $".($base).(random uuid).tmp")
  $content | save -f $tmp
  mv -f $tmp $dest
}

def mantle-supports-elf-relocate [mantle_bin: string]: nothing -> bool {
  if ($mantle_bin | is-empty) or (not ($mantle_bin | path exists)) {
    return false
  }
  let res = (^$mantle_bin elf make-relocatable --help | complete)
  $res.exit_code == 0
}

def main [
  ...store_paths: string                                                      # Input /nix/store/<32-hash>-<name> store paths to relocate
  --dest-store: string = "/mantle/store"                                      # Destination Mantle store root directory
  --mode: string = "prefix"                                                   # Relocation mode: `prefix` (/mantle/store) or `origin` ($ORIGIN for Linux 7.3 eBPF binfmt_misc)
  --state-dir: string = "/var/lib/kiln-mantle/state"                          # Unified Mantle store state directory used with --adopt
  --patchelf: string                                                          # Explicit path to patchelf binary (fallback only when mantle lacks `elf make-relocatable`)
  --readelf: string                                                           # Explicit path to readelf binary
  --mantle-bin: string                                                        # Explicit path to mantle binary (preferred pure-Rust relocator + --adopt)
  --manifest-out: string = "/var/lib/kiln-mantle/mantle-store-manifest.json"  # Atomic JSON manifest output path
  --lazy-roots-out: string = "/var/lib/kiln-mantle/lazy-store-roots.json"     # Atomic lazy-store roots JSON output path
  --substituter: string = "http://127.0.0.1:7780"                             # Local Aspen CAS substituter URL for lazy-store-roots.json
  --adopt                                                                     # Run `mantle store adopt` on each relocated store entry
  --json                                                                      # Emit structured JSON manifest to stdout
]: nothing -> nothing {
  if ($store_paths | is-empty) {
    error make { msg: "at least one /nix/store/<32-hash>-<name> path is required" }
  }
  if ($mode != "prefix") and ($mode != "origin") {
    error make { msg: $"--mode must be 'prefix' or 'origin', got '($mode)'" }
  }

  let dest_store_norm = (normalize-abs-path $dest_store "--dest-store")
  let state_dir_norm = (normalize-abs-path $state_dir "--state-dir")
  let manifest_out_norm = (normalize-abs-path $manifest_out "--manifest-out")
  let lazy_roots_out_norm = (normalize-abs-path $lazy_roots_out "--lazy-roots-out")
  let dest_prefix = $"($dest_store_norm)/"

  let resolved_mantle = (find-optional-mantle ($mantle_bin | default ""))
  let use_pure_rust_relocate = (mantle-supports-elf-relocate $resolved_mantle)
  if ($mode == "origin") and (not $use_pure_rust_relocate) {
    error make { msg: "--mode origin requires a Mantle binary supporting pure-Rust `mantle elf make-relocatable`" }
  }
  let patchelf_bin = if $use_pure_rust_relocate {
    ""
  } else {
    find-tool "patchelf" ($patchelf | default "") ["/mantle/store/*-patchelf-*/bin/patchelf", "/nix/store/*-patchelf-*/bin/patchelf"]
  }
  let readelf_bin = (find-tool "readelf" ($readelf | default "") ["/mantle/store/*-binutils-*/bin/readelf", "/nix/store/*-binutils-*/bin/readelf"])
  let b3sum_bin = (find-tool "b3sum" "" ["/mantle/store/*-b3sum-*/bin/b3sum", "/nix/store/*-b3sum-*/bin/b3sum"])
  let chmod_bin = (find-tool "chmod" "" ["/mantle/store/*-coreutils-*/bin/chmod", "/nix/store/*-coreutils-*/bin/chmod"])

  mut initial_roots = []
  for raw_sp in $store_paths {
    let cleaned = ($raw_sp | str trim | str trim --right --char '/')
    if ($cleaned | str contains "..") {
      error make { msg: $"input store path must not contain '..': ($raw_sp)" }
    }
    let root = (extract-nix-store-root $cleaned)
    if ($root | is-empty) {
      error make { msg: $"input path must be under /nix/store/<32-hash>-<name>: ($raw_sp)" }
    }
    if not ($root | path exists) {
      error make { msg: $"input store path does not exist: ($root)" }
    }
    if not ($root in $initial_roots) {
      $initial_roots = ($initial_roots | append $root)
    }
  }

  mkdir $dest_store_norm
  if $adopt {
    mkdir $state_dir_norm
  }

  let closure_roots = (discover-closure $readelf_bin $initial_roots)
  mut entries = []

  for src in $closure_roots {
    let base = ($src | path basename)
    let relocated = ($dest_store_norm | path join $base)
    mut needs_copy = true
    mut verify_info = { elf_count: 0, nix_refs_remaining: 0, offending: [] }

    if ($relocated | path exists) {
      let existing_check = (verify-entry-zero-nix $readelf_bin $relocated)
      if $existing_check.nix_refs_remaining == 0 {
        $needs_copy = false
        $verify_info = $existing_check
      } else {
        let _ = (^$chmod_bin -R u+w $relocated | complete)
        rm -rf $relocated
      }
    }

    if $needs_copy {
      let stage = ($dest_store_norm | path join $".relocate-($base)-(random uuid).tmp")
      try {
        let src_type = ($src | path type)
        if $src_type == "dir" {
          cp -r -P $src $stage
        } else {
          cp -P $src $stage
        }
        let w_res = (^$chmod_bin -R u+w $stage | complete)
        if $w_res.exit_code != 0 {
          error make { msg: $"chmod -R u+w failed on ($stage): ($w_res.stderr | str trim)" }
        }
        if $use_pure_rust_relocate {
          let r_args = if $mode == "origin" {
            ["elf", "make-relocatable", "--mode", "origin", "--dir", $stage, "--json"]
          } else {
            ["elf", "make-relocatable", "--mode", "prefix", "--dest-store", $dest_store_norm, "--dir", $stage, "--json"]
          }
          let r_res = (^$resolved_mantle ...$r_args | complete)
          if $r_res.exit_code != 0 {
            error make { msg: $"pure-Rust mantle elf make-relocatable failed on ($stage): ($r_res.stderr | str trim)" }
          }
        } else {
          let _ = (patch-entry-elves $patchelf_bin $readelf_bin $stage $dest_prefix)
        }
        let post_check = (verify-entry-zero-nix $readelf_bin $stage)
        if $post_check.nix_refs_remaining > 0 {
          let details = ($post_check.offending | str join "; ")
          error make { msg: $"fail-closed: ELF(s) in ($stage) still reference /nix/store/: ($details)" }
        }
        finalize-entry-permissions $chmod_bin $stage
        mv $stage $relocated
        $verify_info = $post_check
      } catch { |err|
        if ($stage | path exists) {
          let _ = (^$chmod_bin -R u+w $stage | complete)
          rm -rf $stage
        }
        error make { msg: $err.msg }
      }
    }

    let entry_blake3 = (compute-entry-blake3 $b3sum_bin $relocated)

    if $adopt and ($resolved_mantle | is-not-empty) and ($resolved_mantle | path exists) {
      let adopt_res = (
        ^$resolved_mantle store adopt --state-dir $state_dir_norm --store $dest_store_norm --store-prefix $dest_store_norm $relocated
        | complete
      )
      if $adopt_res.exit_code != 0 {
        error make { msg: $"mantle store adopt failed on ($relocated): ($adopt_res.stderr | str trim)" }
      }
    }

    $entries = ($entries | append {
      source: $src
      relocated: $relocated
      elf_count: $verify_info.elf_count
      nix_elf_refs_remaining: $verify_info.nix_refs_remaining
      blake3: $entry_blake3
    })
  }

  let total_remaining = ($entries | get nix_elf_refs_remaining | math sum)
  let zero_verified = ($total_remaining == 0)
  if not $zero_verified {
    error make { msg: $"fail-closed: ($total_remaining) /nix/store/ ELF reference(s) remain after relocation" }
  }

  let relocated_paths = ($entries | get relocated)
  let existing_lazy_paths = if ($lazy_roots_out_norm | path exists) {
    let prev = (try { open --raw $lazy_roots_out_norm | from json } catch { null })
    if $prev != null {
      $prev
      | get -o store_paths
      | default []
      | each { |p| $p | into string | str trim }
      | where { |p| ($p | str starts-with $dest_prefix) and ($p | path exists) }
    } else {
      []
    }
  } else {
    []
  }
  let merged_lazy_paths = ($existing_lazy_paths | append $relocated_paths | uniq | sort)
  let lazy_roots_doc = {
    schema: "mantle.lazy-store-roots.v1"
    store_paths: $merged_lazy_paths
    substituters: [$substituter]
  }
  let lazy_roots_json = (($lazy_roots_doc | to json --indent 2) + "\n")
  write-atomic-json $lazy_roots_out_norm $lazy_roots_json

  let manifest = {
    schema: "onixos.mantle-store-relocation.v1"
    dest_store: $dest_store_norm
    state_dir: $state_dir_norm
    lazy_roots_out: $lazy_roots_out_norm
    relocated_count: ($entries | length)
    zero_nix_elf_verified: $zero_verified
    entries: $entries
  }

  let manifest_json = (($manifest | to json --indent 2) + "\n")
  write-atomic-json $manifest_out_norm $manifest_json

  if $json {
    print $manifest_json
  } else {
    print $"Relocated ($manifest.relocated_count) store entries into ($dest_store_norm) \(zero_nix_elf_verified=true\)"
    print $"Manifest written atomically to ($manifest_out_norm)"
    print $"Lazy-store roots written atomically to ($lazy_roots_out_norm)"
  }
}
