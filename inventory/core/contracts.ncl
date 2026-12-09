# Machine inventory contracts.
#
# Shared contract definitions for the machine registry.
# Imported by machines.ncl.

# --- Tag registry ---
#
# Single source of truth — a typo fails at `ncl export` time
# instead of silently producing a misconfigured machine.
let tag_file_tags = [
  "airplay",
  "amd-gpu",
  "aspen-direct-stream",
  "audio",
  "boot-partition-gc",
  "cloud-hypervisor-guest",
  "cloud-hypervisor-host",
  "cosmic",
  "creative",
  "cross-compile",
  "desktop",
  "dev",
  "dgx-spark",
  "docker",
  "gaming",
  "gpu-unified-memory",
  "greeter",
  "grub-theme",
  "initrd-ssh",
  "kindling-spark",
  "laptop",
  "laptop-input",
  "media",
  "minimal-docs",
  "molten-raft-cohort",
  "molten-raft-cohort-host",
  "nvidia",
  "omnibin",
  "openpgp",
  "password-manager",
  "perf-tuning",
  "pinenote",
  "pro-audio",
  "printing",
  "rdma-cluster",
  "remote-builders",
  "ssd-optimization",
  "swarm-news",
  "taskwarrior",
  "tenstorrent",
  "thunderbolt-link",
  "typst",
  "udev-rules",
  "vllm-cluster-network",
  "xdg-portal",
]
in

let service_tags = [
  "backup",
  "homepage-server",
  "llamacpp-server",
  "llamacpp-worker",
  "llm",
  "llm-client",
  "monitoring",
  "prometheus",
  "qwen-code-client",
  "static-demo",
  "static-test",
  "syncthing",
  "tailnet-brittonr",
  "traefik-desktop",
]
in

let profile_tags = ["hm-laptop", "hm-server"] in

let all_tags = std.array.flatten [tag_file_tags, service_tags, profile_tags] in

# --- Home-manager profile registry ---
let profile_names = ["base", "dev", "noctalia", "creative", "social", "media", "sccache", "kache", "herdr", "radicle", "meshtop"] in

# Auto-computed tags valid for role targeting (clan-core generates these;
# not manually assigned to machines).
let auto_role_tags = ["nixos", "darwin", "all"] in

# --- Exported tag lists (consumed by Nix flake checks) ---
#
# `tagFileTags` lets the Nix-side tag-sync check verify that every
# registered tag has a .nix file and every tag .nix file is registered.
# `autoTagsWithFiles` lists auto-computed tags (e.g. "nixos") that have
# .nix files but aren't manually assigned to machines.
# `allTags` is the full set of manually-assignable tags (consumed by
# services/contracts.ncl for service-instance tag validation).

# --- Contracts ---
{
  tagFileTags = tag_file_tags,
  allTags = all_tags,
  profileNames = profile_names,
  autoTagsWithFiles = ["nixos"],
  autoRoleTags = auto_role_tags,
  allServiceTags = std.array.flatten [all_tags, auto_role_tags],

  Tag =
    std.contract.from_validator (match {
      value if std.is_string value && std.array.elem value all_tags => 'Ok,
      value if std.is_string value =>
        'Error {
          message = "unknown tag: \"%{value}\"",
          notes = ["Valid tags defined in contracts.ncl"],
        },
      _ => 'Error { message = "tag must be a string" },
    }
    ),

  SshHost =
    std.contract.from_validator (match {
      value if std.is_string value
        && std.string.is_match "^([a-zA-Z0-9._-]+@)?[a-zA-Z0-9._-]+$" value => 'Ok,
      value if std.is_string value =>
        'Error { message = "must be [user@]host, got \"%{value}\"" },
      _ => 'Error { message = "must be a string" },
    }
    ),

  System =
    let valid_systems = [
      "x86_64-linux",
      "aarch64-linux",
      "x86_64-darwin",
      "aarch64-darwin",
    ]
    in
    std.contract.from_validator (match {
      value if std.is_string value && std.array.elem value valid_systems => 'Ok,
      value if std.is_string value =>
        'Error {
          message = "unknown system: \"%{value}\"",
          notes = ["Valid: %{std.serialize 'Json valid_systems}"],
        },
      _ => 'Error { message = "system must be a string" },
    }
    ),

  Deploy = {
    targetHost | doc "SSH target (user@host)" | SshHost,
    buildHost | doc "Remote build host; omit to build locally" | SshHost | optional,
  },

  Addresses = {
    lan
      | doc "Direct LAN/mDNS reachable hostname (null = NAT'd, use iroh)"
      | String
      | optional,
  },

  Name =
    std.contract.from_validator (match {
      value if std.is_string value
        && std.string.is_match "^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?$" value
        && std.string.length value <= 63 => 'Ok,
      value if std.is_string value =>
        'Error {
          message = "invalid name: \"%{value}\"",
          notes = ["Must be RFC 1123: alphanumeric, hyphens, 1-63 chars, no leading/trailing hyphen"],
        },
      _ => 'Error { message = "name must be a string" },
    }
    ),

  Machine = {
    name
      | doc "Machine name (sets networking.hostName). Must match the attr key."
      | Name,
    system
      | doc "Nix system double (e.g. x86_64-linux, aarch64-darwin)"
      | System,
    machineClass
      | doc "NixOS or nix-darwin"
      | std.enum.TagOrString
      | [| 'nixos, 'darwin |]
      | default
      = "nixos",
    addresses
      | doc "Network addresses for reaching this machine"
      | Addresses
      | default
      = {},
    tags
      | doc "Tags selecting services, profiles, and tag configs"
      | Array Tag,
    deploy
      | doc "Deployment target and build delegation"
      | Deploy,
  },

  NoConflictingProfiles =
    std.contract.from_validator (fun machines =>
      let profiles = ["hm-laptop", "hm-server"] in
      std.record.to_array machines
      |> std.array.map (fun { field, value } =>
        let hits =
          value.tags
          |> std.array.filter (fun t => std.array.elem t profiles)
        in
        if std.array.length hits > 1 then
          'Error { message = "%{field}: conflicting profiles %{std.serialize 'Json hits}" }
        else
          'Ok
      )
      |> std.array.filter (match { 'Error _ => true, _ => false })
      |> match {
        [] => 'Ok,
        [err, ..] => err,
      }
    ),

  NameMatchesKey =
    std.contract.from_validator (fun machines =>
      std.record.to_array machines
      |> std.array.map (fun { field, value } =>
        if value.name != field then
          'Error { message = "%{field}: name \"%{value.name}\" does not match attr key" }
        else
          'Ok
      )
      |> std.array.filter (match { 'Error _ => true, _ => false })
      |> match {
        [] => 'Ok,
        [err, ..] => err,
      }
    ),

  # Top-level inventory shape.
  Machines = {
    machines | { _ : Machine } | NoConflictingProfiles | NameMatchesKey,
  },

  # Build a from_validator for instance→role ref checking.
  # Callers provide valid tag/machine lists and optional per-role checks.
  mkRefValidator = fun { valid_tags, valid_machines, error_notes, extra_role_errors } =>
    std.contract.from_validator (fun data =>
      let instances = data.instances in
      let errors =
        std.record.to_array instances
        |> std.array.flat_map (fun { field = inst_name, value = inst } =>
          std.record.to_array inst.roles
          |> std.array.flat_map (fun { field = role_name, value = role_val } =>
            let tag_errors =
              if std.record.has_field "tags" role_val && std.is_record role_val.tags then
                std.record.fields role_val.tags
                |> std.array.filter (fun t => !std.array.elem t valid_tags)
                |> std.array.map (fun t =>
                  "%{inst_name}.roles.%{role_name}: unknown tag \"%{t}\""
                )
              else
                []
            in
            let machine_errors =
              if std.record.has_field "machines" role_val && std.is_record role_val.machines then
                std.record.fields role_val.machines
                |> std.array.filter (fun m => !std.array.elem m valid_machines)
                |> std.array.map (fun m =>
                  "%{inst_name}.roles.%{role_name}: unknown machine \"%{m}\""
                )
              else
                []
            in
            let extra = extra_role_errors inst_name role_name role_val in
            std.array.flatten [tag_errors, machine_errors, extra]
          )
        )
      in
      if std.array.length errors > 0 then
        'Error {
          message = std.string.join ", " errors,
          notes = error_notes,
        }
      else
        'Ok
    ),
}
