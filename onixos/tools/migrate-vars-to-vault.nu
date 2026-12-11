#!/usr/bin/env nu
# Pure-Nushell migration CLI: Clan `vars/` (SOPS-encrypted files) -> Aspen Vault
# (`molten vault put`) + non-secret `onix-creds-agent` AF_UNIX credential
# mapping configuration.
#
# Security invariants:
# - Dry-run by default (pass `--apply` to decrypt and upload).
# - Plaintext secret bytes are NEVER written to disk (zero temp files) and NEVER
#   printed to stdout/stderr or logs.
# - In `--apply` mode, each SOPS file is decrypted strictly in-memory via
#   `^sops -d <path>` and piped directly into `molten vault put --file /dev/stdin`.
# - Pure Nushell only: zero `.py`/`.sh`, zero POSIX coreutils (`awk`/`sed`/`grep`/`mktemp`).

# Least-privilege ACL policy mapping Clan generator names to the systemd unit(s),
# systemd `LoadCredential=` identifier(s), and (for shared secrets) target machines.
def acl_policy_table []: nothing -> record {
  {
    # --- Per-machine & shared OnixOS services ---
    "vaultwarden-brittonr-vault": {
      units: ["vaultwarden.service"]
      cred_map: { admin_token: "admin_token" }
    }
    "vaultwarden": {
      units: ["vaultwarden.service"]
      cred_map: { admin_token: "admin_token" }
    }
    "nix-signing-key": {
      units: ["harmonia.service"]
      cred_map: { key: "sign-key-0" }
    }
    "matrix-synapse": {
      units: ["matrix-synapse.service"]
      cred_map: { "synapse-registration_shared_secret": "registration-shared-secret" }
    }
    "matrix-password-brittonr": {
      units: ["matrix-synapse.service"]
      cred_map: { "matrix-password-brittonr": "matrix-password-brittonr" }
    }
    "radicle-node-radicle-forge-bootstrap": {
      units: ["radicle-node.service"]
      cred_map: {
        "node-private-key": "dev.radicle.node.secret"
        "node-public-key": "dev.radicle.node.public"
      }
    }
    "radicle-ci-bot-radicle-forge-ci": {
      units: ["radicle-ci-broker.service"]
      cred_map: {}
    }
    "radicle-seed-replica-radicle-forge-aspen3-seed": {
      units: ["radicle-node.service"]
      cred_map: { "node-private-key": "dev.radicle.node.secret" }
    }
    "radicle-seed-replica-radicle-forge-secondary-seed": {
      units: ["radicle-node.service"]
      cred_map: { "node-private-key": "dev.radicle.node.secret" }
    }
    "renews-bot-passwords": {
      units: ["renews-iroh.service"]
      cred_map: {
        "ada-grok": "bot-ada-grok"
        "britton-grok": "bot-britton-grok"
      }
    }
    "swarm-news-server": {
      units: ["swarm-news.service"]
      cred_map: { "secret-key": "iroh-key" }
    }
    "swarm-news-identity": {
      units: ["swarm-news.service"]
      cred_map: { "secret-key": "swarm-identity-key" }
    }
    "swarm-news-identity-kiln": {
      units: ["kiln-fleet.service"]
      cred_map: { "secret-key": "swarm-identity-kiln" }
    }
    "swarm-news-password-aspen1": {
      units: ["swarm-news.service"]
      cred_map: { password: "bot-aspen1" }
      shared_machines: ["aspen1", "britton-desktop"]
    }
    "swarm-news-password-aspen3": {
      units: ["swarm-news.service"]
      cred_map: { password: "bot-aspen3" }
      shared_machines: ["aspen1", "aspen3", "britton-desktop"]
    }
    "swarm-news-password-britton-desktop": {
      units: ["swarm-news.service"]
      cred_map: { password: "bot-britton-desktop" }
      shared_machines: ["aspen1", "britton-desktop"]
    }
    "swarm-news-password-kiln": {
      units: ["swarm-news.service", "kiln-fleet.service"]
      cred_map: { password: "bot-kiln" }
      shared_machines: ["aspen1", "aspen3", "britton-desktop"]
    }
    "cloudflare-cloudflare-brittonr": {
      units: ["swarm-news-dns.service", "cloudflare-tunnel-setup-aspen1-services.service"]
      cred_map: { api_token: "api_token" }
      shared_machines: ["aspen1", "britton-desktop"]
    }
    "cloudflare-brittonr-vault": {
      units: ["cloudflare-tunnel-setup-aspen1-services.service"]
      cred_map: { api_token: "api_token" }
    }
    "searxng-searxng-aspen1": {
      units: ["searxng.service"]
      cred_map: { "env-file": "searx-env" }
    }
    "searxng-searxng-aspen1-kagi": {
      units: ["searxng.service"]
      cred_map: { "env-file": "kagi-env" }
    }
    "searxng-searxng-aspen1-tidal": {
      units: ["searxng.service"]
      cred_map: { "env-file": "tidal-env" }
    }
    "kiln-fleet-cluster-key": {
      units: ["kiln-fleet.service"]
      cred_map: { "cluster.key": "cluster-key" }
      shared_machines: ["aspen1", "aspen3", "britton-desktop"]
    }
    "kiln-fleet-github-token": {
      units: ["kiln-fleet.service"]
      cred_map: {}
    }
    "kiln-fleet-ssh": {
      units: ["kiln-fleet.service"]
      cred_map: {}
    }
    "slurm-munge-key": {
      units: ["munged.service"]
      cred_map: { "munge.key": "munge.key" }
      shared_machines: ["aspen1", "aspen3", "britton-desktop"]
    }
    "gdrive-vault": {
      units: ["gdrive-vault-mount.service", "gdrive-vault-s3.service"]
      cred_map: {
        "crypt-password": "crypt-password"
        "crypt-salt": "crypt-salt"
        "s3-secret-key": "s3-secret-key"
      }
      shared_machines: ["aspen1", "britton-desktop"]
    }
    "gdrive-backup-primary": {
      units: ["gdrive-vault-mount.service", "gdrive-vault-s3.service", "gdrive-backup-primary.service"]
      cred_map: {
        "rclone-conf": "primary-rclone-conf"
        "restic-password": "restic-password"
      }
      shared_machines: ["aspen1", "britton-desktop"]
    }
    "gdrive-backup-personal": {
      units: ["gdrive-vault-mount.service", "gdrive-vault-s3.service", "gdrive-backup-personal.service"]
      cred_map: {
        "rclone-conf": "personal-rclone-conf"
        "restic-password": "restic-password"
      }
      shared_machines: ["aspen1", "britton-desktop"]
    }
    "grafana": {
      units: ["grafana.service"]
      cred_map: {
        admin_password: "admin_password"
        secret_key: "secret_key"
      }
    }
    "borgbackup": {
      units: ["borgbackup-job-default.service"]
      cred_map: {
        "borgbackup.repokey": "borg-repokey"
        "borgbackup.ssh": "borg-ssh-key"
      }
    }
    "openssh": {
      units: ["sshd.service"]
      cred_map: { "ssh.id_ed25519": "ssh-host-ed25519-key" }
    }
    "openssh-ca": {
      units: ["sshd.service"]
      cred_map: {}
      shared_machines: ["aspen1", "aspen2", "aspen3", "britton-desktop"]
    }
    "initrd-ssh": {
      units: ["sshd.service"]
      cred_map: { "id_ed25519": "initrd-ssh-key" }
    }
    "nix-builder-ssh": {
      units: ["nix-daemon.service"]
      cred_map: { "id_ed25519": "nix-builder-ssh-key" }
    }
    "nix-build-farm-balancer": {
      units: ["nix-build-farm-balancer.service"]
      cred_map: {}
    }
    "nix-build-farm-node": {
      units: ["nix-build-farm-node.service"]
      cred_map: {}
    }
    "nix-build-farm-client": {
      units: ["nix-daemon.service"]
      cred_map: {}
    }
    "nix-build-farm-ca": {
      units: ["nix-build-farm-balancer.service", "nix-build-farm-node.service"]
      cred_map: {}
      shared_machines: ["aspen1", "aspen2", "aspen3", "britton-desktop"]
    }
    "niks3-nix-cache-api": {
      units: ["niks3.service"]
      cred_map: { "api-token": "niks3-api-token" }
      shared_machines: ["aspen1", "britton-desktop"]
    }
    "niks3-nix-cache-metadata-backup": {
      units: ["niks3.service"]
      cred_map: { "aws-env": "niks3-backup-aws-env" }
      shared_machines: ["aspen1", "britton-desktop"]
    }
    "niks3-nix-cache-storage": {
      units: ["niks3.service"]
      cred_map: {}
      shared_machines: ["aspen1", "britton-desktop"]
    }
    "buildbot-github": {
      units: ["buildbot-master.service"]
      cred_map: {}
    }
    "buildbot-worker": {
      units: ["buildbot-worker.service"]
      cred_map: {}
    }
    "user-password-brittonr": {
      units: ["user-password-brittonr.service", "systemd-userdb.service"]
      cred_map: { "user-password-hash": "user-password-hash" }
    }
    "tailscale": {
      units: ["tailscaled-autoconnect.service", "tailscaled.service"]
      cred_map: { auth_key: "tailscale-auth-key" }
    }
    "tailscale-br-tailnet": {
      units: ["tailscaled-autoconnect.service", "tailscaled.service"]
      cred_map: { auth_key: "tailscale-auth-key" }
      shared_machines: ["aspen1", "aspen2", "aspen3", "britton-desktop", "britton-mac-pro"]
    }
    "tailscale-agmail-tailnet": {
      units: ["tailscaled-autoconnect.service", "tailscaled.service"]
      cred_map: { auth_key: "tailscale-agmail-auth-key" }
      shared_machines: ["aspen1", "britton-desktop"]
    }
    "tailscale-gmail-tailnet": {
      units: ["tailscaled-autoconnect.service", "tailscaled.service"]
      cred_map: { auth_key: "tailscale-gmail-auth-key" }
      shared_machines: ["aspen1", "britton-desktop"]
    }
    "tailscale-traefik-fw": {
      units: ["traefik.service"]
      cred_map: {}
      shared_machines: ["britton-fw", "britton-desktop"]
    }
    "mesh-llm-mesh-llm-private-inference-invites": {
      units: ["mesh-llm-mesh-llm-private-inference.service"]
      cred_map: {
        aspen1: "invite-aspen1"
        aspen2: "invite-aspen2"
        aspen3: "invite-aspen3"
        "britton-desktop": "invite-britton-desktop"
        "britton-mac-pro": "invite-britton-mac-pro"
      }
      shared_machines: ["aspen1", "aspen2", "aspen3", "britton-desktop", "britton-mac-pro"]
    }
    "molten-cohort-operator": {
      units: ["molten-node.service"]
      cred_map: {}
      shared_machines: ["aspen1", "aspen2", "aspen3", "britton-desktop"]
    }
    "rustfs-rustfs-cluster": {
      units: ["rustfs.service"]
      cred_map: { "env-file": "rustfs-env" }
      shared_machines: ["aspen1", "aspen2", "aspen3", "britton-desktop"]
    }
    "berkeley-mono-font": {
      units: ["fontconfig-cache.service"]
      cred_map: {}
      shared_machines: ["aspen1", "aspen2", "aspen3", "britton-desktop"]
    }
    "celld-celld-lab": {
      units: ["celld.service"]
      cred_map: {}
      shared_machines: ["aspen1", "britton-desktop"]
    }
    "celld-site-celld": {
      units: ["celld.service"]
      cred_map: {}
      shared_machines: ["aspen1", "britton-desktop"]
    }
    "drift-rustfs-brittonr": {
      units: ["drift.service"]
      cred_map: {}
      shared_machines: ["aspen1", "britton-desktop"]
    }
    "garage-shared": {
      units: ["garage.service"]
      cred_map: {}
      shared_machines: ["aspen1", "aspen3", "britton-desktop"]
    }
    "hermes-gateway-hermes-matrix-gateway": {
      units: ["hermes-gateway.service"]
      cred_map: {}
      shared_machines: ["aspen1"]
    }
    "kache-rustfs-kache-remote": {
      units: ["kache.service"]
      cred_map: {}
      shared_machines: ["aspen1", "britton-desktop"]
    }
    "open-notebook-open-notebook": {
      units: ["open-notebook.service"]
      cred_map: {}
      shared_machines: ["aspen1", "britton-desktop"]
    }
    "thunderbird-thunderbird-desktop": {
      units: ["thunderbird.service"]
      cred_map: {}
      shared_machines: ["britton-desktop"]
    }
  }
}

# Sanitize a raw file/generator name into a valid systemd LoadCredential= identifier
# (`[A-Za-z0-9._-]+`, max 64 chars).
def sanitize_cred_name [raw: string]: nothing -> string {
  let cleaned = (
    $raw
    | str replace --all --regex '[^A-Za-z0-9._-]+' '-'
    | str trim --char '-'
    | str trim --char '.'
  )
  let non_empty = if ($cleaned | is-empty) { "secret" } else { $cleaned }
  if ($non_empty | str length) > 64 {
    $non_empty | str substring 0..63
  } else {
    $non_empty
  }
}

# Sanitize a generator name into a fallback systemd unit name (`<slug>.service`).
def fallback_unit_name [generator: string]: nothing -> string {
  let slug = (
    $generator
    | str replace --all --regex '[^A-Za-z0-9:_@.-]+' '-'
    | str trim --char '-'
    | str trim --char '.'
  )
  let safe = if ($slug | is-empty) { "onix-secret" } else { $slug }
  $"($safe).service"
}

# Resolve ACL policy for a discovered secret entry.
def resolve_acl [
  scope_kind: string
  machine_label: string
  generator: string
  file_name: string
  filter_machine: string
  all_machines: list<string>
  policy: record
]: nothing -> record {
  let entry = ($policy | get -o $generator | default {})
  let units = ($entry | get -o units | default [(fallback_unit_name $generator)])
  let cred_map = ($entry | get -o cred_map | default {})
  let cred_name = (
    $cred_map
    | get -o $file_name
    | default (sanitize_cred_name $"($generator)-($file_name)")
  )
  let allowed_machines = if $scope_kind == "per-machine" {
    [$machine_label]
  } else {
    let declared = ($entry | get -o shared_machines | default [])
    if ($filter_machine | is-not-empty) {
      if ($declared | is-empty) {
        [$filter_machine]
      } else if ($filter_machine in $declared) {
        $declared
      } else {
        []
      }
    } else if ($declared | is-not-empty) {
      $declared
    } else if ($all_machines | is-not-empty) {
      $all_machines
    } else {
      ["aspen1"]
    }
  }
  {
    allowed_units: $units
    allowed_machines: $allowed_machines
    credential_name: $cred_name
  }
}

# List immediate directory entries (name basename + full path) safely.
def list_subdirs [dir: string]: nothing -> list<record> {
  if not ($dir | path exists) {
    return []
  }
  ls -a $dir
  | where type == "dir"
  | each {|row| { name: ($row.name | path basename), path: $row.name } }
  | sort-by name
}

# List immediate regular files (name basename + full path) safely.
def list_files [dir: string]: nothing -> list<record> {
  if not ($dir | path exists) {
    return []
  }
  ls -a $dir
  | where type == "file"
  | each {|row| { name: ($row.name | path basename), path: $row.name } }
  | sort-by name
}

# Discover all Clan vars entries under `<vars_dir>/per-machine` and `<vars_dir>/shared`.
def discover_vars [
  vars_dir: string
  filter_machine: string
]: nothing -> record {
  let policy = (acl_policy_table)
  let per_machine_root = ($vars_dir | path join "per-machine")
  let shared_root = ($vars_dir | path join "shared")

  let all_machine_dirs = (list_subdirs $per_machine_root)
  let all_machines = ($all_machine_dirs | get name)

  let target_machine_dirs = if ($filter_machine | is-not-empty) {
    $all_machine_dirs | where name == $filter_machine
  } else {
    $all_machine_dirs
  }

  mut entries = []
  mut skipped_public = 0
  mut skipped_meta = 0
  mut skipped_unmatched_shared = 0

  # 1. Per-machine secrets: vars/per-machine/<machine>/<generator>/<file>/<leaf>
  for m_dir in $target_machine_dirs {
    let m_name = $m_dir.name
    for gen_dir in (list_subdirs $m_dir.path) {
      let gen_name = $gen_dir.name
      # Skip metadata files directly under generator dir (e.g. .validation-hash)
      let direct_files = (list_files $gen_dir.path)
      $skipped_meta = $skipped_meta + ($direct_files | length)

      for file_dir in (list_subdirs $gen_dir.path) {
        let file_name = $file_dir.name
        for leaf in (list_files $file_dir.path) {
          if $leaf.name == "secret" {
            let acl = (resolve_acl "per-machine" $m_name $gen_name $file_name $filter_machine $all_machines $policy)
            let scope = $"machine:($m_name)"
            $entries = ($entries | append {
              scope_kind: "per-machine"
              machine: $m_name
              scope: $scope
              artifact: $gen_name
              file: $file_name
              secret_id: $"($scope)/($gen_name)/($file_name)"
              clan_ref: $"per-machine/($m_name)/($gen_name)/($file_name)"
              source_path: $leaf.path
              allowed_machines: $acl.allowed_machines
              allowed_units: $acl.allowed_units
              credential_name: $acl.credential_name
            })
          } else if $leaf.name == "value" {
            $skipped_public = $skipped_public + 1
          } else {
            $skipped_meta = $skipped_meta + 1
          }
        }
      }
    }
  }

  # 2. Shared secrets: vars/shared/<generator>/<file>/<leaf>
  for gen_dir in (list_subdirs $shared_root) {
    let gen_name = $gen_dir.name
    let direct_files = (list_files $gen_dir.path)
    $skipped_meta = $skipped_meta + ($direct_files | length)

    for file_dir in (list_subdirs $gen_dir.path) {
      let file_name = $file_dir.name
      for leaf in (list_files $file_dir.path) {
        if $leaf.name == "secret" {
          let acl = (resolve_acl "shared" "" $gen_name $file_name $filter_machine $all_machines $policy)
          if ($acl.allowed_machines | is-empty) {
            $skipped_unmatched_shared = $skipped_unmatched_shared + 1
          } else {
            $entries = ($entries | append {
              scope_kind: "shared"
              machine: "*"
              scope: "shared"
              artifact: $gen_name
              file: $file_name
              secret_id: $"shared/($gen_name)/($file_name)"
              clan_ref: $"shared/($gen_name)/($file_name)"
              source_path: $leaf.path
              allowed_machines: $acl.allowed_machines
              allowed_units: $acl.allowed_units
              credential_name: $acl.credential_name
            })
          }
        } else if $leaf.name == "value" {
          $skipped_public = $skipped_public + 1
        } else {
          $skipped_meta = $skipped_meta + 1
        }
      }
    }
  }

  {
    entries: $entries
    skipped_public: $skipped_public
    skipped_meta: $skipped_meta
    skipped_unmatched_shared: $skipped_unmatched_shared
    discovered_machines: $all_machines
  }
}

# Build deduplicated non-secret `onix-creds-agent` `AgentConfig` mapping document.
def build_agent_map [
  entries: list<record>
  machine: string
  vault_server: string
]: nothing -> record {
  let target_machine = if ($machine | is-not-empty) { $machine } else { "fleet" }
  mut seen = {}
  mut mappings = []
  for item in $entries {
    for unit in $item.allowed_units {
      let key = $"($unit)/($item.credential_name)"
      if not ($key in $seen) {
        $seen = ($seen | insert $key true)
        $mappings = ($mappings | append {
          unit: $unit
          credential_name: $item.credential_name
          scope: $item.scope
          artifact: $item.artifact
          file: $item.file
        })
      }
    }
  }
  {
    machine_name: $target_machine
    vault_endpoints: [$vault_server]
    cache_path: "/var/lib/onix-creds-agent/cache.json"
    peer_policy: "strict_systemd"
    mappings: $mappings
  }
}

# Decrypt one SOPS secret strictly in-memory and upload it to Aspen Vault
# via `molten vault put --file /dev/stdin`. Plaintext never touches disk or logs.
def upload_secret [
  item: record
  vault_bin: string
  vault_server: string
  allow_offline_cache: bool
  max_lease_secs: int
]: nothing -> record {
  mut put_args = [
    "vault"
    "put"
    "--id"
    $item.secret_id
    "--file"
    "/dev/stdin"
    "--max-lease-secs"
    ($max_lease_secs | into string)
    "--server"
    $vault_server
  ]
  for m in $item.allowed_machines {
    $put_args = ($put_args | append ["--machine" $m])
  }
  for u in $item.allowed_units {
    $put_args = ($put_args | append ["--unit" $u])
  }
  if $allow_offline_cache {
    $put_args = ($put_args | append ["--allow-offline-cache"])
  }

  let decrypted = (do { ^sops -d $item.source_path } | complete)
  if $decrypted.exit_code != 0 {
    return {
      secret_id: $item.secret_id
      status: "decrypt_failed"
      detail: ($decrypted.stderr | str trim)
    }
  }

  let final_put_args = $put_args
  let put_res = (
    do { $decrypted.stdout | ^$vault_bin ...$final_put_args } | complete
  )
  if $put_res.exit_code != 0 {
    return {
      secret_id: $item.secret_id
      status: "upload_failed"
      detail: ($put_res.stderr | str trim)
    }
  }

  {
    secret_id: $item.secret_id
    status: "uploaded"
    detail: "ok"
  }
}

# Migrate Clan SOPS `vars/` secrets into Aspen Vault (`molten vault`).
# Safe dry-run by default; pass `--apply` to decrypt in-memory and upload.
def main [
  --vars-dir: string = "vars"                     # Path to Clan vars/ directory
  --machine: string = ""                          # Optional filter to one machine (e.g. aspen1, aspen2)
  --vault-server: string = "http://127.0.0.1:8443" # Aspen Vault HTTP endpoint
  --vault-bin: string = "molten"                  # Path or name of the Aspen Vault (`molten`) binary
  --apply                                         # Decrypt in-memory via sops and upload to Aspen Vault (default: dry-run)
  --emit-agent-map: string = ""                   # Optional output path for non-secret onix-creds-agent config JSON
  --json                                          # Emit structured JSON report instead of tables
  --allow-offline-cache                           # Grant allow_offline_cache=true on uploaded ACLs
  --max-lease-secs: int = 3600                    # Secret lease duration in seconds (1..=2592000)
] {
  if not ($vars_dir | path exists) {
    error make { msg: $"vars directory not found: ($vars_dir)" }
  }
  if $max_lease_secs <= 0 or $max_lease_secs > 2592000 {
    error make { msg: $"--max-lease-secs must be between 1 and 2592000, got ($max_lease_secs)" }
  }

  let discovered = (discover_vars $vars_dir $machine)
  let entries = $discovered.entries

  let per_machine_count = ($entries | where scope_kind == "per-machine" | length)
  let shared_count = ($entries | where scope_kind == "shared" | length)

  mut results = []
  for item in $entries {
    if $apply {
      let res = (upload_secret $item $vault_bin $vault_server $allow_offline_cache $max_lease_secs)
      $results = ($results | append ($item | merge $res))
    } else {
      $results = ($results | append ($item | merge { status: "dry-run", detail: "not applied" }))
    }
  }

  let uploaded_count = ($results | where status == "uploaded" | length)
  let dry_run_count = ($results | where status == "dry-run" | length)
  let failed_count = ($results | where { |r| $r.status != "uploaded" and $r.status != "dry-run" } | length)

  let agent_map_emitted = if ($emit_agent_map | is-not-empty) {
    let map_doc = (build_agent_map $entries $machine $vault_server)
    let parent = ($emit_agent_map | path dirname)
    if ($parent | is-not-empty) and ($parent != ".") and (not ($parent | path exists)) {
      mkdir $parent
    }
    ($map_doc | to json --indent 2) + "\n" | save --force $emit_agent_map
    {
      path: $emit_agent_map
      mapping_count: ($map_doc.mappings | length)
    }
  } else {
    null
  }

  let summary = {
    mode: (if $apply { "apply" } else { "dry-run" })
    vars_dir: $vars_dir
    machine_filter: (if ($machine | is-empty) { "all" } else { $machine })
    vault_server: $vault_server
    total_secrets: ($entries | length)
    per_machine_secrets: $per_machine_count
    shared_secrets: $shared_count
    skipped_public_files: $discovered.skipped_public
    skipped_meta_files: $discovered.skipped_meta
    skipped_unmatched_shared: $discovered.skipped_unmatched_shared
    uploaded: $uploaded_count
    dry_run: $dry_run_count
    failed: $failed_count
    agent_map: $agent_map_emitted
  }

  let table_rows = (
    $results
    | each {|r|
        {
          secret_id: $r.secret_id
          scope_kind: $r.scope_kind
          allowed_machines: ($r.allowed_machines | str join ",")
          allowed_units: ($r.allowed_units | str join ",")
          credential_name: $r.credential_name
          status: $r.status
        }
      }
  )

  if $json {
    {
      summary: $summary
      entries: $table_rows
    } | to json --indent 2 | print
  } else {
    print "=== Clan vars/ -> Aspen Vault Migration Summary ==="
    print ($summary | table --expand)
    if ($table_rows | is-not-empty) {
      print ""
      print ($table_rows | table --width 160)
    }
  }

  if $failed_count > 0 {
    exit 1
  }
}
