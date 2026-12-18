#!/usr/bin/env nu
# Gate 10: Quorum Reproducibility Verifier for OnixOS Mantle build outputs.
#
# Compares BLAKE3 generation digests across two or more peers (local Mantle build
# outputs / generation dirs, Gate receipts, precomputed BLAKE3 digests, SSH peers,
# or Mantle CAS HTTP endpoints) and fails closed if any peer is unreachable or
# disagrees.
#
# Usage examples:
#   quorum-verify.nu aspen1=/nix/store/...-onixos-system-aspen3 aspen2=/nix/store/...-onixos-system-aspen3
#   quorum-verify.nu aspen1=blake3:<64hex> aspen2=/tmp/gate9-proof.json aspen3=ssh://aspen3/nix/store/...
#   quorum-verify.nu --min-peers 3 aspen1=http://aspen1:7777/v1/digest/... aspen2=... aspen3=...

const KEY_MANIFEST_FILES = [
  "activate"
  "activation.d"
  "artifacts.plan"
  "bin/switch-to-configuration"
  "boot-commit"
  "etc-copies"
  "etc-entries"
  "init"
  "init-interface-version"
  "initrd"
  "install-bootloader"
  "kernel-params"
  "onixos-host.json"
  "pre-switch-check"
  "switch-inhibitors"
  "users/groups.plan"
  "users/password-files"
  "users/shadow"
  "users/users.plan"
  "wrappers"
]

def find-b3sum [] {
  let in_path = (which b3sum | get -o 0.path | default "")
  if ($in_path | is-not-empty) {
    return $in_path
  }
  for cand in ["/run/current-system/sw/bin/b3sum"] {
    if ($cand | path exists) {
      return $cand
    }
  }
  let store_hits = (glob "/nix/store/*-b3sum-*/bin/b3sum")
  if ($store_hits | is-not-empty) {
    return ($store_hits | last)
  }
  error make { msg: "b3sum not found in PATH or /nix/store" }
}

def b3-file [b3sum: string, path: string]: nothing -> string {
  let res = (do { ^$b3sum --no-names $path } | complete)
  if $res.exit_code != 0 {
    error make { msg: $"b3sum failed on ($path): ($res.stderr | str trim)" }
  }
  $res.stdout | str trim | split row -r '\s+' | first
}

def b3-string [b3sum: string, text: string]: nothing -> string {
  let res = ($text | do { ^$b3sum --no-names - } | complete)
  if $res.exit_code != 0 {
    error make { msg: $"b3sum stdin failed: ($res.stderr | str trim)" }
  }
  $res.stdout | str trim | split row -r '\s+' | first
}

def read-symlink-target [path: string]: nothing -> string {
  let res = (do { ^readlink $path } | complete)
  if $res.exit_code == 0 {
    $res.stdout | str trim
  } else {
    ""
  }
}

# Canonical BLAKE3 manifest digest matching verify-host-boot-login.sh & onix-onixos-deploy.sh
def compute-gen-blake3 [b3sum: string, gen_dir: string]: nothing -> string {
  mut lines = ["onixos-generation-manifest-v1"]

  for rel in $KEY_MANIFEST_FILES {
    let p = ($gen_dir | path join $rel)
    if ($p | path exists) and (($p | path type) == "file") {
      let h = (b3-file $b3sum $p)
      $lines = ($lines | append $"file ($rel) ($h)")
    } else {
      $lines = ($lines | append $"missing ($rel)")
    }
  }

  for link_name in ["kernel", "systemd"] {
    let p = ($gen_dir | path join $link_name)
    let ptype = (try { $p | path type } catch { "" })
    if $ptype == "symlink" {
      let tgt = (read-symlink-target $p)
      $lines = ($lines | append $"link ($link_name) ($tgt)")
    } else if ($p | path exists) {
      let real = ($p | path expand)
      $lines = ($lines | append $"path ($link_name) ($real)")
    } else {
      $lines = ($lines | append $"missing ($link_name)")
    }
  }

  let sw_bin = ($gen_dir | path join "sw/bin")
  if ($sw_bin | path exists) {
    let entries = (ls -a $sw_bin | get name | sort)
    for full in $entries {
      let base = ($full | path basename)
      let ptype = (try { $full | path type } catch { "" })
      if $ptype == "symlink" {
        let tgt = (read-symlink-target $full)
        $lines = ($lines | append $"swbin ($base) -> ($tgt)")
      } else if $ptype == "file" {
        let h = (b3-file $b3sum $full)
        $lines = ($lines | append $"swbin ($base) ($h)")
      }
    }
  }

  for scope in ["system", "user"] {
    let udir = ($gen_dir | path join "etc/systemd" $scope)
    if not ($udir | path exists) {
      continue
    }
    let find_res = (do { ^find $udir -mindepth 1 "(" -type f -o -type l ")" } | complete)
    if $find_res.exit_code == 0 {
      let unit_paths = (
        $find_res.stdout
        | lines
        | where {|x| ($x | is-not-empty) }
        | sort
      )
      for full in $unit_paths {
        let rel = ($full | str replace $"($gen_dir)/" "")
        let ptype = (try { $full | path type } catch { "" })
        if $ptype == "symlink" {
          let tgt = (read-symlink-target $full)
          $lines = ($lines | append $"unit-link ($rel) -> ($tgt)")
        } else if $ptype == "file" {
          let h = (b3-file $b3sum $full)
          $lines = ($lines | append $"unit-file ($rel) ($h)")
        }
      }
    }
  }

  let manifest = (($lines | str join "\n") + "\n")
  b3-string $b3sum $manifest
}

def compute-generic-dir-blake3 [b3sum: string, dir_path: string]: nothing -> string {
  let find_res = (do { ^find $dir_path -mindepth 1 "(" -type f -o -type l ")" } | complete)
  if $find_res.exit_code != 0 {
    error make { msg: $"find failed on ($dir_path): ($find_res.stderr | str trim)" }
  }
  mut lines = ["onixos-dir-manifest-v1"]
  let paths = ($find_res.stdout | lines | where {|x| ($x | is-not-empty) } | sort)
  for full in $paths {
    let rel = ($full | str replace $"($dir_path)/" "")
    let ptype = (try { $full | path type } catch { "" })
    if $ptype == "symlink" {
      let tgt = (read-symlink-target $full)
      $lines = ($lines | append $"link ($rel) -> ($tgt)")
    } else if $ptype == "file" {
      let h = (b3-file $b3sum $full)
      $lines = ($lines | append $"file ($rel) ($h)")
    }
  }
  b3-string $b3sum (($lines | str join "\n") + "\n")
}

def normalize-hex-digest [raw: string]: nothing -> string {
  let trimmed = ($raw | str trim | str lowercase)
  let clean = if ($trimmed | str starts-with "blake3:") {
    $trimmed | str substring 7..
  } else {
    $trimmed
  }
  if ($clean =~ '^[0-9a-f]{64}$') {
    $clean
  } else {
    ""
  }
}

def resolve-ssh-peer [host: string, remote_path: string]: nothing -> record {
  let remote_script = r#'
set -eu
P="$1"
B3SUM="$(command -v b3sum 2>/dev/null || ls /nix/store/*-b3sum-*/bin/b3sum 2>/dev/null | tail -n 1 || true)"
[ -x "$B3SUM" ] || { echo "b3sum not found on remote host" >&2; exit 1; }
if [ -f "$P" ]; then
  "$B3SUM" --no-names "$P"
elif [ -d "$P" ]; then
  PY="$(command -v python3 2>/dev/null || ls /nix/store/*-python3-*/bin/python3 2>/dev/null | grep -v minimal | tail -n 1 || true)"
  [ -x "$PY" ] || { echo "python3 not found on remote host" >&2; exit 1; }
  "$PY" - "$P" "$B3SUM" <<'PYEOF'
import os, subprocess, sys
g, b3 = sys.argv[1], sys.argv[2]
def hf(p): return subprocess.check_output([b3, "--no-names", p], text=True).strip().split()[0]
lines = ["onixos-generation-manifest-v1"]
for rel in ["activate","activation.d","artifacts.plan","bin/switch-to-configuration","boot-commit","etc-copies","etc-entries","init","init-interface-version","initrd","install-bootloader","kernel-params","onixos-host.json","pre-switch-check","switch-inhibitors","users/groups.plan","users/password-files","users/shadow","users/users.plan","wrappers"]:
    p = os.path.join(g, rel)
    lines.append(f"file {rel} {hf(p)}" if os.path.isfile(p) else f"missing {rel}")
for ln in ("kernel", "systemd"):
    p = os.path.join(g, ln)
    lines.append(f"link {ln} {os.readlink(p)}" if os.path.islink(p) else (f"path {ln} {os.path.realpath(p)}" if os.path.exists(p) else f"missing {ln}"))
sw = os.path.join(g, "sw/bin")
if os.path.isdir(sw):
    for n in sorted(os.listdir(sw)):
        p = os.path.join(sw, n)
        lines.append(f"swbin {n} -> {os.readlink(p)}" if os.path.islink(p) else f"swbin {n} {hf(p)}")
for sc in ("system", "user"):
    ud = os.path.join(g, "etc/systemd", sc)
    if os.path.isdir(ud):
        ents = []
        for r, ds, fs in os.walk(ud):
            for f in fs:
                full = os.path.join(r, f)
                ents.append((os.path.relpath(full, g), full))
        for rel, full in sorted(ents, key=lambda x: x[0]):
            lines.append(f"unit-link {rel} -> {os.readlink(full)}" if os.path.islink(full) else f"unit-file {rel} {hf(full)}")
p = subprocess.run([b3, "--no-names", "-"], input=("\n".join(lines) + "\n").encode(), stdout=subprocess.PIPE, check=True)
print(p.stdout.decode().strip().split()[0])
PYEOF
else
  echo "missing remote path: $P" >&2
  exit 1
fi
'#
  let res = ($remote_script | do { ^ssh -o BatchMode=yes -o ConnectTimeout=10 $host -- sh -s -- $remote_path } | complete)
  if $res.exit_code != 0 {
    return { ok: false, digest: "", error: ($res.stderr | str trim | default $"ssh exit ($res.exit_code)") }
  }
  let digest = (normalize-hex-digest ($res.stdout | lines | last | default ""))
  if ($digest | is-empty) {
    return { ok: false, digest: "", error: $"remote peer ($host) returned non-BLAKE3 output: ($res.stdout | str trim)" }
  }
  { ok: true, digest: $digest, error: "" }
}

def resolve-http-peer [b3sum: string, url: string]: nothing -> record {
  let fetched = (try { http get --max-time 15sec --raw $url } catch {|e| return { ok: false, digest: "", error: $e.msg } })
  let direct = (normalize-hex-digest $fetched)
  if ($direct | is-not-empty) {
    return { ok: true, digest: $direct, error: "" }
  }
  let parsed = (try { $fetched | from json } catch { null })
  if ($parsed != null) and (($parsed | describe) | str starts-with "record") {
    let cand = ($parsed | get -o generation_blake3 | default ($parsed | get -o digest | default ($parsed | get -o blake3 | default "")))
    let norm = (normalize-hex-digest ($cand | into string))
    if ($norm | is-not-empty) {
      return { ok: true, digest: $norm, error: "" }
    }
  }
  # Fallback: hash raw Mantle CAS payload body with BLAKE3
  let body_b3 = (b3-string $b3sum $fetched)
  { ok: true, digest: $body_b3, error: "" }
}

def resolve-peer-spec [b3sum: string, idx: int, spec: string]: nothing -> record {
  let parsed_label = if ($spec =~ '^[A-Za-z0-9._-]+=' ) {
    let parts = ($spec | split row -n 2 "=")
    { peer: $parts.0, source: $parts.1 }
  } else {
    { peer: $"peer-($idx + 1)", source: $spec }
  }

  let peer = $parsed_label.peer
  let src = $parsed_label.source

  # 1. Explicit precomputed BLAKE3 digest
  let direct_hex = (normalize-hex-digest $src)
  if ($direct_hex | is-not-empty) {
    return { peer: $peer, source: $src, kind: "digest", digest: $direct_hex, ok: true, error: "" }
  }

  # 2. SSH peer: ssh://<host>/<path>
  if ($src | str starts-with "ssh://") {
    let rest = ($src | str substring 6..)
    let slash_idx = ($rest | str index-of "/")
    if $slash_idx < 1 {
      return { peer: $peer, source: $src, kind: "ssh", digest: "", ok: false, error: $"malformed ssh:// spec: ($src)" }
    }
    let host = ($rest | str substring 0..<$slash_idx)
    let rpath = ($rest | str substring $slash_idx..)
    let r = (resolve-ssh-peer $host $rpath)
    return { peer: $peer, source: $src, kind: "ssh", digest: $r.digest, ok: $r.ok, error: $r.error }
  }

  # 3. HTTP/HTTPS Mantle CAS endpoint
  if ($src | str starts-with "http://") or ($src | str starts-with "https://") {
    let r = (resolve-http-peer $b3sum $src)
    return { peer: $peer, source: $src, kind: "mantle-cas-http", digest: $r.digest, ok: $r.ok, error: $r.error }
  }

  # 4. Local filesystem path (generation dir, receipt JSON, generic dir, or file)
  if not ($src | path exists) {
    return { peer: $peer, source: $src, kind: "local", digest: "", ok: false, error: $"path does not exist: ($src)" }
  }

  let expanded = ($src | path expand)
  let ptype = ($expanded | path type)
  if $ptype == "dir" {
    let is_gen = (($expanded | path join "onixos-host.json") | path exists) or (($expanded | path join "activate") | path exists)
    if $is_gen {
      let d = (try { compute-gen-blake3 $b3sum $expanded } catch {|e| return { peer: $peer, source: $src, kind: "onixos-generation", digest: "", ok: false, error: $e.msg } })
      return { peer: $peer, source: $expanded, kind: "onixos-generation", digest: $d, ok: true, error: "" }
    } else {
      let d = (try { compute-generic-dir-blake3 $b3sum $expanded } catch {|e| return { peer: $peer, source: $src, kind: "directory", digest: "", ok: false, error: $e.msg } })
      return { peer: $peer, source: $expanded, kind: "directory", digest: $d, ok: true, error: "" }
    }
  }

  # JSON receipt / manifest file with generation_blake3 or digest field
  if ($expanded | str ends-with ".json") {
    let parsed = (try { open $expanded } catch { null })
    if ($parsed != null) and (($parsed | describe) | str starts-with "record") {
      let cand = ($parsed | get -o generation_blake3 | default ($parsed | get -o digest | default ""))
      let norm = (normalize-hex-digest ($cand | into string))
      if ($norm | is-not-empty) {
        return { peer: $peer, source: $expanded, kind: "receipt-json", digest: $norm, ok: true, error: "" }
      }
    }
  }

  let d = (try { b3-file $b3sum $expanded } catch {|e| return { peer: $peer, source: $src, kind: "file", digest: "", ok: false, error: $e.msg } })
  { peer: $peer, source: $expanded, kind: "file", digest: $d, ok: true, error: "" }
}

# Gate 10 Quorum Reproducibility Verifier: compares BLAKE3 digests across N peers (fail-closed).
def main [
  --min-peers: int = 2     # Minimum number of agreeing peers required for quorum (default: 2)
  --json-out: string = ""  # Optional file path to write the quorum JSON verdict
  ...peers: string         # Peer specs: [name=]<gen-dir | receipt.json | file | blake3:hex | ssh://host/path | http://...>
] {
  if $min_peers < 2 {
    error make { msg: "--min-peers must be >= 2 for quorum verification" }
  }

  let b3sum = (find-b3sum)

  mut resolved = []
  mut idx = 0
  for spec in $peers {
    let entry = (resolve-peer-spec $b3sum $idx $spec)
    $resolved = ($resolved | append $entry)
    $idx = $idx + 1
  }

  let total = ($resolved | length)
  let failed_peers = ($resolved | where {|p| not $p.ok })
  let ok_digests = ($resolved | where {|p| $p.ok } | get digest | uniq)

  let enough_peers = ($total >= $min_peers)
  let all_ok = (($failed_peers | length) == 0)
  let unanimous = (($ok_digests | length) == 1)

  let quorum_passed = ($enough_peers and $all_ok and $unanimous)
  let agreed_digest = if $quorum_passed { ($ok_digests | first) } else { null }

  mut errors = []
  if not $enough_peers {
    $errors = ($errors | append $"insufficient peers: got ($total), required at least ($min_peers)")
  }
  for fp in $failed_peers {
    $errors = ($errors | append $"peer ($fp.peer) failed: ($fp.error)")
  }
  if $all_ok and ($total >= 2) and (not $unanimous) {
    $errors = ($errors | append $"digest disagreement across peers: ($ok_digests | str join ', ')")
  }

  let report = {
    schema: "onixos.quorum-verify.v1"
    quorum_passed: $quorum_passed
    digest: $agreed_digest
    min_peers: $min_peers
    peer_count: $total
    peers: $resolved
    errors: $errors
  }

  let rendered = ($report | to json --indent 2)
  if ($json_out | is-not-empty) {
    $rendered | save --force $json_out
  }
  print $rendered

  if not $quorum_passed {
    exit 1
  }
}
