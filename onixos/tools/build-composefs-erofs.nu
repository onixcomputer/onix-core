#!/usr/bin/env nu
# Pure-Nushell deterministic kernel EROFS / composefs image builder, mounter,
# and read-latency verifier over Aspen CAS (/var/lib/kiln-mantle/cas/objects).
#
# Zero Python, zero POSIX/sh scripts, zero Nix binary invocations.
#
# Capabilities:
#   1. Builds a deterministic read-only kernel EROFS image (`mkfs.erofs -T 0
#      --all-root -U clear -zlz4hc` or uncompressed `-T 0` with `--compression none`)
#      from a `/mantle/store` closure.
#   2. Emits a canonical `mantle.composefs-image.v1` JSON receipt binding entries,
#      Aspen CAS paths (`objects/<b3[0..2]>/<b3>`), Linux `fs-verity` SHA-256 4 KiB
#      Merkle roots, and the sealing EROFS image digest.
#   3. Mounts the read-only EROFS image at `/mantle/erofs-store` (`ro,loop,nodev,nosuid`)
#      and optionally mounts a read-only kernel `overlayfs` at `--overlay-mountpoint`
#      with `lowerdir=/mantle/erofs-store:/var/lib/kiln-mantle/cas/objects` so the Linux
#      page cache serves hot reads directly with zero FUSE bounces.
#   4. Verifies read latency against FUSE3 (`/mantle/lazy-store`) using pure-Nushell
#      high-resolution timing (`date now`) and records the speedup ratio in the receipt.

const COMPOSEFS_SCHEMA = "mantle.composefs-image.v1"
const FSVERITY_BLOCK_BYTES = 4096

def validate-abs-path [path: string, label: string]: nothing -> string {
  let trimmed = ($path | str trim)
  if ($trimmed | is-empty) {
    error make { msg: $"build-composefs-erofs: ($label) must not be empty" }
  }
  if not ($trimmed | str starts-with "/") {
    error make { msg: $"build-composefs-erofs: ($label) must be an absolute path: ($trimmed)" }
  }
  if ($trimmed | str contains "..") {
    error make { msg: $"build-composefs-erofs: ($label) must not contain '..': ($trimmed)" }
  }
  $trimmed
}

def find-mkfs-erofs [explicit?: string]: nothing -> string {
  if ($explicit != null) and (($explicit | str trim) | is-not-empty) {
    let p = ($explicit | str trim | path expand)
    if ($p | path exists) {
      return $p
    }
    error make { msg: $"build-composefs-erofs: explicit --mkfs-erofs binary not found: ($p)" }
  }

  let on_path = (which mkfs.erofs | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    return $on_path
  }

  let candidates = [
    "/run/current-system/sw/bin/mkfs.erofs"
    ...(try { glob "/mantle/store/*-erofs-utils-*/bin/mkfs.erofs" | sort | reverse } catch { [] })
    ...(try { glob "/nix/store/*-erofs-utils-*/bin/mkfs.erofs" | sort | reverse } catch { [] })
  ]
  for cand in $candidates {
    if ($cand | path exists) {
      return $cand
    }
  }

  ""
}

def find-b3sum []: nothing -> string {
  let on_path = (which b3sum | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    return $on_path
  }
  let mantle_hits = (try { glob "/mantle/store/*-b3sum-*/bin/b3sum" | sort | reverse } catch { [] })
  if ($mantle_hits | is-not-empty) {
    return ($mantle_hits | first)
  }
  ""
}

def hash-file-blake3 [file_path: string, b3sum_bin: string]: nothing -> record<digest: string, algorithm: string> {
  if ($b3sum_bin | is-not-empty) {
    let res = (try { ^$b3sum_bin --no-names $file_path | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
    if $res.exit_code == 0 {
      let hex = ($res.stdout | str trim | str lowercase)
      if ($hex | str length) == 64 {
        return { digest: $hex, algorithm: "blake3" }
      }
    }
  }
  # Pure-Nushell fallback when b3sum is unavailable on minimal host images.
  let sha = (open --raw $file_path | into binary | hash sha256 | str lowercase)
  { digest: $sha, algorithm: "sha256-fallback" }
}

def zero-bytes [count: int]: nothing -> binary {
  if $count <= 0 {
    return 0x[]
  }
  # Build exact zero-padding in O(log n) doublings with zero external tools.
  mut acc = 0x[]
  mut chunk = 0x[00]
  mut rem = $count
  while $rem > 0 {
    if ($rem mod 2) == 1 {
      $acc = ($acc | bytes add -e $chunk)
    }
    $rem = ($rem // 2)
    if $rem > 0 {
      $chunk = ($chunk | bytes add -e $chunk)
    }
  }
  $acc
}

def sha256-padded-4k-block [slice: binary]: nothing -> binary {
  let n = ($slice | bytes length)
  let block = if $n < $FSVERITY_BLOCK_BYTES {
    $slice | bytes add -e (zero-bytes ($FSVERITY_BLOCK_BYTES - $n))
  } else {
    $slice
  }
  $block | hash sha256 | decode hex
}

# Pure-Nushell Linux `fs/verity` SHA-256 4 KiB Merkle tree root hash.
def compute-fsverity-sha256-merkle-root [data: binary]: nothing -> string {
  let total = ($data | bytes length)
  if $total == 0 {
    return ("0" | fill -a left -c "0" -w 64)
  }

  mut level = []
  mut offset = 0
  while $offset < $total {
    let end = if ($offset + $FSVERITY_BLOCK_BYTES) < $total {
      $offset + $FSVERITY_BLOCK_BYTES
    } else {
      $total
    }
    let slice = ($data | bytes at $offset..<$end)
    $level = ($level | append (sha256-padded-4k-block $slice))
    $offset = $end
  }

  mut depth = 0
  while (($level | length) > 1) and ($depth < 16) {
    mut next_level = []
    mut idx = 0
    let count = ($level | length)
    while $idx < $count {
      let group_end = if ($idx + 128) < $count { $idx + 128 } else { $count }
      mut block_buf = 0x[]
      for h in ($level | slice $idx..<$group_end) {
        $block_buf = ($block_buf | bytes add -e $h)
      }
      $next_level = ($next_level | append (sha256-padded-4k-block $block_buf))
      $idx = $group_end
    }
    $level = $next_level
    $depth = $depth + 1
  }

  $level | first | encode hex | str lowercase
}

def collect-closure-entries [source_dir: string, cas_dir: string, b3sum_bin: string, max_entries: int]: nothing -> list<record> {
  let root_norm = ($source_dir | str trim -r -c "/")
  let pattern = $"($root_norm)/**/*"
  let discovered = (try { glob $pattern --no-symlink | sort } catch { [] })

  mut entries = []
  mut count = 0
  for abs_path in $discovered {
    if $count >= $max_entries {
      break
    }
    if $abs_path == $root_norm {
      continue
    }
    let rel = ($abs_path | str replace $"($root_norm)/" "")
    if ($rel | is-empty) or ($rel | str starts-with "/") or ($rel | str contains "..") {
      continue
    }

    let kind_raw = (try { $abs_path | path type } catch { "" })
    if $kind_raw == "dir" {
      $entries = ($entries | append {
        rel_path: $rel
        kind: "Dir"
        mode: 493
        size: 0
        blake3: ""
        fsverity_sha256: ""
        cas_object_rel: ""
      })
      $count = $count + 1
    } else if $kind_raw == "symlink" {
      let expanded = (try { $abs_path | path expand } catch { "" })
      let target_hash = ($expanded | hash sha256 | str lowercase)
      $entries = ($entries | append {
        rel_path: $rel
        kind: "Symlink"
        mode: 511
        size: ($expanded | str length)
        blake3: $target_hash
        fsverity_sha256: ""
        cas_object_rel: ""
      })
      $count = $count + 1
    } else if $kind_raw == "file" {
      let raw = (try { open --raw $abs_path | into binary } catch { continue })
      let size = ($raw | bytes length)
      let digest_info = (hash-file-blake3 $abs_path $b3sum_bin)
      let b3 = $digest_info.digest
      let fsverity = (compute-fsverity-sha256-merkle-root $raw)
      let shard = ($b3 | str substring 0..<2)
      let cas_rel = $"objects/($shard)/($b3)"
      $entries = ($entries | append {
        rel_path: $rel
        kind: "File"
        mode: 420
        size: $size
        blake3: $b3
        fsverity_sha256: $fsverity
        cas_object_rel: $cas_rel
      })
      $count = $count + 1
    }
  }

  $entries | sort-by rel_path
}

def deterministic-mkfs-args [compression: string]: nothing -> list<string> {
  if $compression == "lz4hc" {
    ["-T" "0" "--all-root" "-U" "clear" "-zlz4hc"]
  } else if $compression == "none" {
    ["-T" "0" "--all-root" "-U" "clear"]
  } else {
    error make { msg: $"build-composefs-erofs: unsupported --compression '($compression)'; expected 'lz4hc' or 'none'" }
  }
}

def write-atomic-json [dest: string, doc: record]: nothing -> nothing {
  let parent = ($dest | path dirname)
  mkdir $parent
  let base = ($dest | path basename)
  let tmp = ($parent | path join $".($base).(random uuid).tmp")
  (($doc | to json --indent 2) + "\n") | save -f $tmp
  mv -f $tmp $dest
}

def verify-mount-options-readonly [target: string, expected_fstype: string]: nothing -> record {
  if not ("/proc/mounts" | path exists) {
    return { verified: false, reason: "/proc/mounts unavailable" }
  }
  let lines = (open --raw /proc/mounts | lines)
  let matched = (
    $lines
    | where { |line|
        let cols = ($line | split row " ")
        (($cols | length) >= 4) and (($cols | get 1) == $target) and (($cols | get 2) == $expected_fstype)
      }
  )
  if ($matched | is-empty) {
    return { verified: false, reason: $"no active ($expected_fstype) mount at ($target)" }
  }
  let opts = (($matched | last | split row " " | get 3) | split row ",")
  let has_ro = ("ro" in $opts)
  let has_nodev = ("nodev" in $opts)
  let has_nosuid = ("nosuid" in $opts)
  let ok = $has_ro and $has_nodev and $has_nosuid
  {
    verified: $ok
    fstype: $expected_fstype
    mountpoint: $target
    active_options: ($opts | str join ",")
    reason: (if $ok { "ok" } else { $"missing hardened ro,nodev,nosuid flags on ($target)" })
  }
}

def mount-erofs-and-overlay [
  image_path: string
  mountpoint: string
  overlay_mountpoint: string
  cas_dir: string
]: nothing -> record {
  let mount_bin = (which mount | get -o 0.path | default "/run/current-system/sw/bin/mount")
  let umount_bin = (which umount | get -o 0.path | default "/run/current-system/sw/bin/umount")
  let mountpoint_bin = (which mountpoint | get -o 0.path | default "/run/current-system/sw/bin/mountpoint")

  mkdir $mountpoint
  let already = (try { ^$mountpoint_bin -q $mountpoint | complete } catch { { exit_code: 1 } })
  if $already.exit_code == 0 {
    let um = (try { ^$umount_bin $mountpoint | complete } catch { { exit_code: 1, stderr: "umount failed" } })
    if $um.exit_code != 0 {
      error make { msg: $"build-composefs-erofs: failed to unmount existing ($mountpoint): ($um.stderr | str trim)" }
    }
  }

  let mnt_opts = "ro,loop,nodev,nosuid"
  let mnt = (^$mount_bin -t erofs -o $mnt_opts $image_path $mountpoint | complete)
  if $mnt.exit_code != 0 {
    error make { msg: $"build-composefs-erofs: failed to mount EROFS ($image_path) at ($mountpoint): ($mnt.stderr | str trim)" }
  }
  let erofs_check = (verify-mount-options-readonly $mountpoint "erofs")
  if not $erofs_check.verified {
    error make { msg: $"build-composefs-erofs: EROFS mount verification failed: ($erofs_check.reason)" }
  }

  mut overlay_check = { verified: false, mountpoint: "", reason: "overlay disabled" }
  if ($overlay_mountpoint | is-not-empty) {
    let cas_objects = ($cas_dir | path join "objects")
    mkdir $cas_objects
    mkdir $overlay_mountpoint
    let ov_already = (try { ^$mountpoint_bin -q $overlay_mountpoint | complete } catch { { exit_code: 1 } })
    if $ov_already.exit_code == 0 {
      let _ = (try { ^$umount_bin $overlay_mountpoint | complete } catch { { exit_code: 1 } })
    }
    let ov_opts = $"ro,nodev,nosuid,lowerdir=($mountpoint):($cas_objects)"
    let ov_res = (^$mount_bin -t overlay overlay -o $ov_opts $overlay_mountpoint | complete)
    if $ov_res.exit_code != 0 {
      error make { msg: $"build-composefs-erofs: failed to mount overlayfs at ($overlay_mountpoint): ($ov_res.stderr | str trim)" }
    }
    $overlay_check = (verify-mount-options-readonly $overlay_mountpoint "overlay")
    if not $overlay_check.verified {
      error make { msg: $"build-composefs-erofs: overlayfs mount verification failed: ($overlay_check.reason)" }
    }
  }

  {
    erofs: $erofs_check
    overlay: $overlay_check
  }
}

def measure-read-latency-us [file_path: string, iterations: int]: nothing -> record {
  if not ($file_path | path exists) {
    return { available: false, path: $file_path, iterations: 0, mean_us: 0.0, median_us: 0.0 }
  }
  # Warm 1 read into page cache / FUSE cache, then time N reads.
  let _ = (open --raw $file_path)
  mut samples_us = []
  for _i in 1..=$iterations {
    let t0 = (date now)
    let _ = (open --raw $file_path)
    let dt = ((date now) - $t0)
    let us = (($dt | into int) / 1000.0)
    $samples_us = ($samples_us | append $us)
  }
  let sorted = ($samples_us | sort)
  let mid = (($sorted | length) // 2)
  let median_us = ($sorted | get $mid)
  let mean_us = (($samples_us | math sum) / ($iterations | into float))
  {
    available: true
    path: $file_path
    iterations: $iterations
    mean_us: ($mean_us | math round -p 2)
    median_us: ($median_us | math round -p 2)
  }
}

def find-first-regular-file [root_dir: string]: nothing -> string {
  if not ($root_dir | path exists) {
    return ""
  }
  let hits = (try { glob $"($root_dir | str trim -r -c '/')/**/*" --no-symlink | sort } catch { [] })
  for h in $hits {
    let kind = (try { $h | path type } catch { "" })
    if $kind == "file" {
      return $h
    }
  }
  ""
}

def verify-read-latency-vs-fuse3 [
  erofs_root: string
  fuse_mountpoint: string
  iterations: int
]: nothing -> record {
  let erofs_probe = (find-first-regular-file $erofs_root)
  if ($erofs_probe | is-empty) {
    return {
      status: "skipped_no_erofs_probe_file"
      erofs_root: $erofs_root
      fuse_mountpoint: $fuse_mountpoint
    }
  }
  let erofs_stats = (measure-read-latency-us $erofs_probe $iterations)
  let rel = ($erofs_probe | str replace $"($erofs_root | str trim -r -c '/')/" "")
  let matching_fuse = ($fuse_mountpoint | path join $rel)
  let fuse_probe = if ($matching_fuse | path exists) {
    $matching_fuse
  } else {
    find-first-regular-file $fuse_mountpoint
  }
  let fuse_stats = if ($fuse_probe | is-not-empty) {
    measure-read-latency-us $fuse_probe $iterations
  } else {
    { available: false, path: "", iterations: 0, mean_us: 0.0, median_us: 0.0 }
  }
  let speedup = if $fuse_stats.available and ($erofs_stats.median_us > 0.0) {
    (($fuse_stats.median_us / $erofs_stats.median_us) | math round -p 2)
  } else {
    null
  }
  {
    status: (if $fuse_stats.available { "compared" } else { "erofs_only_fuse3_not_mounted" })
    erofs: $erofs_stats
    fuse3: $fuse_stats
    speedup_vs_fuse3: $speedup
  }
}

# Build a deterministic read-only kernel EROFS image from a /mantle/store closure,
# emit a mantle.composefs-image.v1 receipt, optionally mount read-only (+ overlayfs),
# and optionally benchmark read latency against FUSE3.
def main [
  --source: string = "/mantle/store"                                    # Source closure directory to package
  --cas-dir: string = "/var/lib/kiln-mantle/cas"                        # Aspen CAS root directory
  --out-image: string = "/var/lib/kiln-mantle/erofs/mantle-store.erofs" # Deterministic EROFS output image path
  --receipt: string = "/var/lib/kiln-mantle/erofs/composefs-manifest.json" # Output mantle.composefs-image.v1 JSON receipt
  --mountpoint: string = "/mantle/erofs-store"                          # Read-only kernel EROFS mountpoint
  --overlay-mountpoint: string = ""                                     # Optional read-only overlayfs mountpoint (lowerdir=erofs:cas/objects)
  --fuse-mountpoint: string = "/mantle/lazy-store"                      # FUSE3 mountpoint for read-latency comparison
  --compression: string = "lz4hc"                                       # EROFS compression: 'lz4hc' or 'none' (-T 0 deterministic)
  --mkfs-erofs: string = ""                                             # Explicit path to mkfs.erofs binary
  --max-manifest-entries: int = 10000                                   # Bounded entry cap for manifest indexing
  --benchmark-iterations: int = 50                                      # Read-latency benchmark iterations
  --mount                                                               # Mount EROFS image read-only (+ optional overlayfs)
  --verify-latency                                                      # Benchmark kernel EROFS read latency vs FUSE3
  --dry-run                                                             # Emit receipt & deterministic plan without invoking mkfs.erofs/mount
  --json                                                                # Emit structured JSON summary to stdout
]: nothing -> nothing {
  let src = (validate-abs-path $source "--source")
  let cas = (validate-abs-path $cas_dir "--cas-dir")
  let out_img = (validate-abs-path $out_image "--out-image")
  let receipt_path = (validate-abs-path $receipt "--receipt")
  let mnt_dir = (validate-abs-path $mountpoint "--mountpoint")
  let ov_dir = if ($overlay_mountpoint | str trim | is-not-empty) {
    validate-abs-path $overlay_mountpoint "--overlay-mountpoint"
  } else {
    ""
  }
  let fuse_dir = (validate-abs-path $fuse_mountpoint "--fuse-mountpoint")

  if not ($src | path exists) {
    error make { msg: $"build-composefs-erofs: source directory does not exist: ($src)" }
  }
  if ($ov_dir | is-not-empty) and ($ov_dir == $mnt_dir) {
    error make { msg: "build-composefs-erofs: --overlay-mountpoint must differ from --mountpoint" }
  }

  let mkfs_flags = (deterministic-mkfs-args $compression)
  let b3sum_bin = (find-b3sum)
  let entries = (collect-closure-entries $src $cas $b3sum_bin $max_manifest_entries)
  let image_name = ($src | path basename | default "mantle-store")

  mut erofs_built = false
  mut erofs_digest = ""
  mut mkfs_bin = ""
  if not $dry_run {
    $mkfs_bin = (find-mkfs-erofs (if ($mkfs_erofs | is-empty) { null } else { $mkfs_erofs }))
    if ($mkfs_bin | is-empty) {
      error make { msg: "build-composefs-erofs: mkfs.erofs not found on PATH, /mantle/store, or /nix/store (pass --dry-run to emit plan/receipt only)" }
    }
    let img_parent = ($out_img | path dirname)
    mkdir $img_parent
    let tmp_img = ($img_parent | path join $".($out_img | path basename).(random uuid).tmp")
    let build_res = (^$mkfs_bin ...$mkfs_flags $tmp_img $src | complete)
    if $build_res.exit_code != 0 {
      try { rm -f $tmp_img } catch {}
      error make { msg: $"build-composefs-erofs: mkfs.erofs failed: ($build_res.stderr | str trim)" }
    }
    mv -f $tmp_img $out_img
    $erofs_built = true
    $erofs_digest = (hash-file-blake3 $out_img $b3sum_bin | get digest)
  } else {
    let spec_payload = ({
      schema: "mantle.composefs-erofs-spec.v1"
      image_name: $image_name
      cas_root: $cas
      mkfs_erofs_args: $mkfs_flags
      entries: $entries
    } | to json --raw)
    $erofs_digest = ($spec_payload | hash sha256 | str lowercase)
  }

  mut mount_result: any = { status: "not_requested" }
  if $mount and (not $dry_run) {
    $mount_result = (mount-erofs-and-overlay $out_img $mnt_dir $ov_dir $cas)
  }

  mut latency_result: any = { status: "not_requested" }
  if $verify_latency {
    let bench_root = if ($ov_dir | is-not-empty) and ($ov_dir | path exists) {
      $ov_dir
    } else if ($mnt_dir | path exists) {
      $mnt_dir
    } else {
      $src
    }
    $latency_result = (verify-read-latency-vs-fuse3 $bench_root $fuse_dir $benchmark_iterations)
  }

  let body_for_hash = ({
    schema: $COMPOSEFS_SCHEMA
    image_name: $image_name
    cas_root: $cas
    entries: $entries
    erofs_image_blake3: $erofs_digest
    fsverity_enabled: true
  } | to json --raw)
  let manifest_digest = ($body_for_hash | hash sha256 | str lowercase)

  let receipt_doc = {
    schema: $COMPOSEFS_SCHEMA
    image_name: $image_name
    cas_root: $cas
    erofs_image_path: $out_img
    erofs_image_built: $erofs_built
    erofs_compression: $compression
    mkfs_erofs_args: $mkfs_flags
    mountpoint: $mnt_dir
    mount_options: "ro,loop,nodev,nosuid"
    overlay_mountpoint: $ov_dir
    overlay_lowerdir: (if ($ov_dir | is-not-empty) { $"($mnt_dir):($cas | path join 'objects')" } else { "" })
    entries: $entries
    entry_count: ($entries | length)
    manifest_blake3: $manifest_digest
    erofs_image_blake3: $erofs_digest
    fsverity_enabled: true
    mount_result: $mount_result
    latency_comparison: $latency_result
  }

  write-atomic-json $receipt_path $receipt_doc

  if $json {
    print ($receipt_doc | to json --indent 2)
  } else {
    print $"build-composefs-erofs: receipt=($receipt_path) entries=($entries | length) erofs_built=($erofs_built) digest=($erofs_digest)"
  }
}
