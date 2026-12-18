#!/usr/bin/env nu
# Atomic Lattice Stage 4 (Node 12):
#   1. Exports all 5 Mantle-built coding agents from their per-arm states into a
#      content-addressed local binary cache (`$out_dir/cas-cache`).
#   2. Pulls those 5 agents into a wrapper build state, builds & syntax-checks
#      all 7 pure zero-Nix Mantle wrapper recipes (`agy-second`,
#      `antigravity-second`, `*-rex-osc7501-setup`, `rex-osc7501-hook`), and
#      pushes them into `$out_dir/cas-cache`.
#   3. Imports all 12 closures into `~/.local/state/onix/systemd-host/{state,store}`
#      via `mantle --nix-compat store pull --all --trust-unsigned`.
#   4. Computes exact NAR SHA-256 SRI + BLAKE3 digests for every built output
#      using a streaming zero-Nix NAR serializer, emitting `published.json`.

const AGENT_PKGS = [
  "antigravity-cli"
  "antigravity-hub"
  "claude-code"
  "codex"
  "omp"
]

const WRAPPER_PKGS = [
  "agy-second"
  "antigravity-second"
  "agy-rex-osc7501-setup"
  "claude-rex-osc7501-setup"
  "codex-rex-osc7501-setup"
  "gemini-rex-osc7501-setup"
  "rex-osc7501-hook"
]

const PINNED_PYTHON3 = "/nix/store/xahxrjs30p3mw0a42bqg9ikgkikskw8m-python3-3.14.8/bin/python3"

def find-python3 [] {
  let from_path = (which python3 | get -o 0.path | default "")
  if ($from_path | is-not-empty) {
    $from_path
  } else if ($PINNED_PYTHON3 | path exists) {
    $PINNED_PYTHON3
  } else {
    error make { msg: $"python3 not found in PATH or at ($PINNED_PYTHON3)" }
  }
}

def compute-nar-hashes [py: string, target_path: string] {
  let script = '
import base64, hashlib, json, os, stat, struct, subprocess, sys

root = sys.argv[1]
sha = hashlib.sha256()
b3_proc = subprocess.Popen(
    ["b3sum", "--no-names"],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
)
total_bytes = 0

def write_raw(data: bytes):
    global total_bytes
    sha.update(data)
    b3_proc.stdin.write(data)
    total_bytes += len(data)

def write_str(s):
    if isinstance(s, str):
        s = s.encode("utf-8")
    n = len(s)
    write_raw(struct.pack("<Q", n))
    write_raw(s)
    rem = n & 7
    if rem:
        write_raw(b"\x00" * (8 - rem))

def write_file_contents(path: str, size: int):
    write_raw(struct.pack("<Q", size))
    written = 0
    with open(path, "rb") as fh:
        while True:
            chunk = fh.read(1048576)
            if not chunk:
                break
            write_raw(chunk)
            written += len(chunk)
    if written != size:
        raise RuntimeError(f"short read on {path}: {written} != {size}")
    rem = size & 7
    if rem:
        write_raw(b"\x00" * (8 - rem))

def dump_node(path: str):
    write_str("nix-archive-1")
    def rec(p: str):
        write_str("(")
        st = os.lstat(p)
        mode = st.st_mode
        if stat.S_ISLNK(mode):
            write_str("type")
            write_str("symlink")
            write_str("target")
            write_str(os.readlink(p))
        elif stat.S_ISDIR(mode):
            write_str("type")
            write_str("directory")
            entries = sorted(os.listdir(p), key=lambda name: name.encode("utf-8"))
            for name in entries:
                write_str("entry")
                write_str("(")
                write_str("name")
                write_str(name)
                write_str("node")
                rec(os.path.join(p, name))
                write_str(")")
        elif stat.S_ISREG(mode):
            write_str("type")
            write_str("regular")
            if mode & 0o111:
                write_str("executable")
                write_str("")
            write_str("contents")
            write_file_contents(p, st.st_size)
        else:
            raise RuntimeError(f"unsupported file type in NAR: {p}")
        write_str(")")
    rec(path)

dump_node(root)
b3_proc.stdin.close()
b3_out, b3_err = b3_proc.communicate()
if b3_proc.returncode != 0:
    raise RuntimeError(f"b3sum failed: {b3_err.decode()}")

nar_hash = "sha256-" + base64.b64encode(sha.digest()).decode("ascii")
blake3_hex = b3_out.decode("ascii").strip()
print(json.dumps({
    "nar_hash": nar_hash,
    "blake3": blake3_hex,
    "nar_size": total_bytes,
}))
'
  let res = (^$py -c $script $target_path | complete)
  if $res.exit_code != 0 {
    error make { msg: $"NAR hash computation failed for ($target_path): ($res.stderr)" }
  }
  $res.stdout | from json
}

def main [
  --repo: string = "/home/brittonr/git/onix-core"
  --out-dir: string = "/tmp/onixos-llm-agents-updater"
  --target-state-dir: string = ""
  --target-store: string = ""
  --skip-import
] {
  let eff_target_state = if ($target_state_dir | is-not-empty) {
    $target_state_dir
  } else {
    $env.ONIX_TARGET_STATE_DIR? | default ($env.HOME | path join ".local/state/onix/systemd-host/state")
  }
  let eff_target_store = if ($target_store | is-not-empty) {
    $target_store
  } else {
    $env.ONIX_TARGET_STORE? | default ($env.HOME | path join ".local/state/onix/systemd-host/store")
  }

  let cas_cache = ($out_dir | path join "cas-cache")
  let wrappers_state = ($out_dir | path join "mantle-state-wrappers")
  let wrappers_store = ($out_dir | path join "mantle-store")
  mkdir $cas_cache $wrappers_state $wrappers_store

  let py = (find-python3)
  let git_res = (^git -C $repo rev-parse --short=12 HEAD | complete)
  let git_rev = if $git_res.exit_code == 0 {
    ($git_res.stdout | str trim)
  } else {
    "local"
  }
  let source_rev = $"mantle-llm-agents/($git_rev)"

  mut published = {}

  # 1. Push all 5 built coding-agent outputs into local content-addressed cache.
  for pkg in $AGENT_PKGS {
    let receipt_file = ($out_dir | path join $"build-($pkg).json")
    if not ($receipt_file | path exists) {
      error make { msg: $"missing agent build receipt: ($receipt_file)" }
    }
    let rec = (open $receipt_file)
    if (not $rec.built) or (not $rec.smoke_ok) {
      error make { msg: $"agent ($pkg) was not built and smoke-verified" }
    }
    let arm_state = ($out_dir | path join $"mantle-state-($pkg)")
    let base_name = ($rec.store_path | path basename)
    let push_res = (^mantle --nix-compat --state-dir $arm_state --store $wrappers_store store push --trust-unsigned --to $cas_cache $base_name | complete)
    if $push_res.exit_code != 0 {
      error make { msg: $"mantle store push failed for ($pkg) ($base_name): ($push_res.stderr)" }
    }
    let hashes = (compute-nar-hashes $py $rec.disk_path)
    $published = ($published | insert $pkg {
      pkg: $pkg
      kind: "agent"
      version: $rec.version
      store_path: $rec.store_path
      disk_path: $rec.disk_path
      nar_hash: $hashes.nar_hash
      blake3: $hashes.blake3
      nar_size: $hashes.nar_size
      source_rev: $source_rev
      system: "X86_64Linux"
      outputs: ["out"]
    })
  }

  # 2. Build, syntax-check, push, and hash all 7 pure zero-Nix wrapper recipes.
  #    Build `agy-second` inside `mantle-state-antigravity-cli` and
  #    `antigravity-second` inside `mantle-state-antigravity-hub` so both reuse
  #    their locally signed parent agent build without re-fetching/re-extracting.
  for w in $WRAPPER_PKGS {
    let recipe = ($repo | path join $"onixos/packages/llm-agents/($w).ncl")
    if not ($recipe | path exists) {
      error make { msg: $"missing wrapper Mantle recipe: ($recipe)" }
    }
    let build_state = if $w == "agy-second" {
      ($out_dir | path join "mantle-state-antigravity-cli")
    } else if $w == "antigravity-second" {
      ($out_dir | path join "mantle-state-antigravity-hub")
    } else {
      $wrappers_state
    }
    let build_res = (^mantle --nix-compat --state-dir $build_state --store $wrappers_store build --no-substitute $recipe | complete)
    if $build_res.exit_code != 0 {
      error make { msg: $"mantle build failed for wrapper ($w): ($build_res.stderr)" }
    }
    let disk_path = ($build_res.stdout | lines | last | split row " " | first)
    let base_name = ($disk_path | path basename)
    let store_path = $"/nix/store/($base_name)"
    let bin_path = ($disk_path | path join "bin" $w)
    if not ($bin_path | path exists) {
      error make { msg: $"wrapper ($w) missing executable ($bin_path)" }
    }
    let syntax_res = (^bash -n $bin_path | complete)
    if $syntax_res.exit_code != 0 {
      error make { msg: $"wrapper ($w) failed bash -n: ($syntax_res.stderr)" }
    }

    let push_res = (^mantle --nix-compat --state-dir $build_state --store $wrappers_store store push --trust-unsigned --to $cas_cache $base_name | complete)
    if $push_res.exit_code != 0 {
      error make { msg: $"mantle store push failed for wrapper ($w) ($base_name): ($push_res.stderr)" }
    }
    let hashes = (compute-nar-hashes $py $disk_path)
    $published = ($published | insert $w {
      pkg: $w
      kind: "wrapper"
      version: "native"
      store_path: $store_path
      disk_path: $disk_path
      nar_hash: $hashes.nar_hash
      blake3: $hashes.blake3
      nar_size: $hashes.nar_size
      source_rev: $source_rev
      system: "X86_64Linux"
      outputs: ["out"]
    })
  }

  # 4. Validate strict OnixOS CatalogLock invariants on all 12 entries.
  for entry in ($published | values) {
    if not ($entry.store_path =~ '^/nix/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+$') {
      error make { msg: $"invalid store_path for ($entry.pkg): ($entry.store_path)" }
    }
    if not ($entry.nar_hash =~ '^sha256-[A-Za-z0-9+/]{43}=$') {
      error make { msg: $"invalid nar_hash for ($entry.pkg): ($entry.nar_hash)" }
    }
    if not ($entry.blake3 =~ '^[0-9a-f]{64}$') {
      error make { msg: $"invalid blake3 for ($entry.pkg): ($entry.blake3)" }
    }
  }

  # 5. Import all 12 closures into the target Mantle systemd-host store.
  let imported = if $skip_import {
    false
  } else {
    mkdir $eff_target_state $eff_target_store
    let pull_res = (^mantle --nix-compat --state-dir $eff_target_state --store $eff_target_store store pull --all --trust-unsigned --from $cas_cache | complete)
    if $pull_res.exit_code != 0 {
      error make { msg: $"mantle store pull into ($eff_target_state) failed: ($pull_res.stderr)" }
    }
    for entry in ($published | values) {
      let expected = ($eff_target_store | path join ($entry.store_path | path basename))
      if not ($expected | path exists) {
        error make { msg: $"target store missing imported output ($expected)" }
      }
    }
    true
  }

  let doc = {
    schema: "onixos.llm-agents-published.v1"
    published_at: (date now | format date "%Y-%m-%dT%H:%M:%SZ")
    cas_cache_dir: $cas_cache
    target_state_dir: $eff_target_state
    target_store: $eff_target_store
    imported_into_target_store: $imported
    source_rev: $source_rev
    count: ($published | columns | length)
    packages: $published
  }
  $doc | to json --indent 2 | save -f ($out_dir | path join "published.json")
  print $"PUBLISHED_CAS_COUNT=($doc.count)"
  print $"PUBLISHED_CAS_IMPORTED=($imported)"
  print "PUBLISHED_CAS_OK=true"
}
