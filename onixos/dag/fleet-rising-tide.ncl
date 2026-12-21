# Declarative Polyglot Fleet Release `mantle dag` Pipeline (`fleet-rising-tide`).
#
# End-to-end zero-Nix, direct-LAN Iroh QUIC release graph with explicit BLAKE3
# early-cutoff keys across 4 stages (22 topologically ordered nodes):
#   1. `tcb`              : `noble-fleet-tcb` (Lean 4.35 -> dual-ISA `.npkg v3`)
#   2. `rust-binaries`    : `onix`, `molten`, `kiln`, `mantle`, `onixos-rescue`
#                           for `x86_64-linux` and `aarch64-linux`
#   3. `host-generations` : `aspen1`, `aspen2`, `aspen3`, `britton-desktop`,
#      & `guest-images`     `britton-mac-pro` + `chaoscontrol` guest image
#   4. `verification`     : `verify-tcb-x86_64`, `verify-tcb-aarch64`,
#                           `verify-closure`, `repeatability-gate`,
#                           `promote-check` (Rising-Tide & Aspen receipts)
#
# Eagerly validated at Nickel evaluation time via `dag-schema.build_dag`
# (`std.seq _validated`). Exports cleanly via:
#   nickel export --format json onixos/dag/fleet-rising-tide.ncl
let dag_schema = import "dag-schema.ncl" in

let canonical_state_dir = "/var/lib/kiln-mantle/state" in
let canonical_remote_builders_file = "/etc/kiln/mantle-remote-builders.json" in
let canonical_action_result_trust_file = "/etc/kiln/mantle-action-result-trust.json" in
let canonical_cas_peers_file = "/etc/kiln/mantle-cas-peers.json" in
let canonical_onixos_lib_dir = "/var/lib/onixos-builder/onixos/lib" in
let canonical_onixos_modules_dir = "/var/lib/onixos-builder/onixos/modules" in
let canonical_recipes_dir = "/var/lib/onixos-builder/recipes" in
let canonical_fleet_tcb_ca_dir =
  "/nix/store/g5swcjd1wpsk4g10afy411dy1plkbiwf-noble-fleet-tcb-npkg-v3-4e714792"
in
let pinned_fleet_tcb_manifest_blake3 =
  "c77f6aa680baf5d5e09c09b95565e9ed6c2ecc8e2a8c290eefee8259ee818e47"
in

let mk_rust_binary_node = fun pkg arch node_deps =>
  let arch_slug = if arch == "x86_64-linux" then "x86_64" else "aarch64" in
  let target_triple =
    if arch == "x86_64-linux" then
      "x86_64-unknown-linux-gnu"
    else
      "aarch64-unknown-linux-gnu"
  in
  {
    id = "%{pkg}-%{arch_slug}",
    stage = "rust-binaries",
    language = "rust",
    system = arch,
    builder_route = arch,
    deps = node_deps,
    early_cutoff = {
      strategy = "rmeta-interface-blake3",
      key_inputs = [
        "%{pkg}:cargo-lock-blake3",
        "%{pkg}:rmeta-abi-blake3",
        "rustc-toolchain:%{target_triple}",
        "noble-fleet-tcb:npkg-v3-abi-blake3",
      ],
      output_digest_kind = "blake3",
    },
    command = [
      "mantle",
      "build",
      "--state-dir",
      canonical_state_dir,
      "--p2p-offload",
      "auto",
      "--json",
      "%{canonical_recipes_dir}/%{pkg}-%{arch_slug}.ncl",
    ],
    outputs = [
      "bin/%{pkg}-%{arch_slug}",
      "receipt/%{pkg}-%{arch_slug}.mantle-action-result-v1.json",
    ],
    action_result_schema = "mantle-action-result-v1",
    state_dir = canonical_state_dir,
  }
in

let mk_host_gen_node = fun host arch inventory_path catalog_path node_deps =>
  {
    id = "gen-%{host}",
    stage = "host-generations",
    language = "nickel",
    system = arch,
    builder_route = arch,
    deps = node_deps,
    early_cutoff = {
      strategy = "closure-manifest-blake3",
      key_inputs = [
        "%{host}:inventory-eval-blake3",
        "%{host}:catalog-lock-blake3",
        "noble-fleet-tcb:npkg-v3-abi-blake3",
        "rust-binaries:%{arch}:blake3",
      ],
      output_digest_kind = "blake3",
    },
    command = [
      "onix",
      "build",
      host,
      "--inventory",
      inventory_path,
      "--lib",
      canonical_onixos_lib_dir,
      "--services",
      canonical_onixos_modules_dir,
      "--services",
      "onixos/services",
      "--catalog",
      catalog_path,
      "--state-dir",
      canonical_state_dir,
      "--json",
    ],
    outputs = [
      "generation/%{host}.closure.json",
      "receipt/gen-%{host}.mantle-action-result-v1.json",
    ],
    action_result_schema = "mantle-action-result-v1",
    state_dir = canonical_state_dir,
  }
in

let mk_verify_tcb_node = fun arch =>
  let arch_slug = if arch == "x86_64-linux" then "x86_64" else "aarch64" in
  {
    id = "verify-tcb-%{arch_slug}",
    stage = "verification",
    language = "nushell",
    system = arch,
    builder_route = arch,
    deps = [
      "noble-fleet-tcb",
      "onix-%{arch_slug}",
    ],
    early_cutoff = {
      strategy = "receipt-digest-blake3",
      key_inputs = [
        "noble-fleet-tcb:npkg-v3-abi-blake3",
        "fleet-tcb-manifest:%{pinned_fleet_tcb_manifest_blake3}",
        "onix-%{arch_slug}:blake3",
      ],
      output_digest_kind = "blake3",
    },
    command = [
      "onix",
      "verify-tcb",
      "--ca-dir",
      canonical_fleet_tcb_ca_dir,
      "--expected-manifest-blake3",
      pinned_fleet_tcb_manifest_blake3,
      "--exec-smoke",
      "--json",
    ],
    outputs = [
      "receipt/verify-tcb-%{arch_slug}.rising-tide.json",
    ],
    action_result_schema = "mantle-action-result-v1",
    state_dir = canonical_state_dir,
  }
in

let x86_64_rust_deps = [
  "noble-fleet-tcb",
  "onix-x86_64",
  "molten-x86_64",
  "kiln-x86_64",
  "mantle-x86_64",
  "onixos-rescue-x86_64",
]
in

let aarch64_rust_deps = [
  "noble-fleet-tcb",
  "onix-aarch64",
  "molten-aarch64",
  "kiln-aarch64",
  "mantle-aarch64",
  "onixos-rescue-aarch64",
]
in

let all_generation_deps = [
  "gen-aspen1",
  "gen-aspen2",
  "gen-aspen3",
  "gen-britton-desktop",
  "gen-britton-mac-pro",
  "guest-chaoscontrol",
]
in

dag_schema.build_dag {
  schema = "mantle.dag.v1",
  name = "fleet-rising-tide",
  description = "Polyglot Rising-Tide fleet release DAG: Lean 4.35 dual-ISA noble-fleet-tcb -> dual-arch Rust fleet binaries -> 5 OnixOS host generations + chaoscontrol guest -> dual-ISA onix verify-tcb & onix verify-closure & Aspen promotion receipts.",
  transport = "iroh-only",
  action_result_schema = "mantle-action-result-v1",
  state_dir = canonical_state_dir,
  cas_peers_file = canonical_cas_peers_file,
  remote_builders_file = canonical_remote_builders_file,
  action_result_trust_file = canonical_action_result_trust_file,
  aspen_receipt_ports = [
    "onix.rising-tide.receipts.v1",
    "onix.rising-tide.schedules.v1",
  ],
  nodes = [
    # Stage 1: Lean 4.35 Fleet Security TCB -> dual-ISA .npkg v3
    {
      id = "noble-fleet-tcb",
      stage = "tcb",
      language = "lean",
      system = "dual-isa",
      builder_route = "x86_64-linux",
      deps = [],
      early_cutoff = {
        strategy = "abi-manifest-blake3",
        key_inputs = [
          "lean-4.35-toolchain-blake3",
          "noble-fleet-tcb:lakefile-blake3",
          "noble-fleet-tcb:kernel-theorems-blake3",
          "noble-fleet-tcb:npkg-v3-abi-blake3",
        ],
        output_digest_kind = "blake3",
      },
      command = [
        "mantle",
        "build",
        "--state-dir",
        canonical_state_dir,
        "--p2p-offload",
        "auto",
        "--json",
        "%{canonical_recipes_dir}/noble-fleet-tcb.ncl",
      ],
      outputs = [
        "npkg/noble-fleet-tcb-dual-isa.npkg-v3",
        "manifest/noble-fleet-tcb-abi.blake3.json",
        "receipt/noble-fleet-tcb.mantle-action-result-v1.json",
      ],
      action_result_schema = "mantle-action-result-v1",
      state_dir = canonical_state_dir,
    },

    # Stage 2: Rust fleet binaries (x86_64-linux & aarch64-linux) with .rmeta early cutoff
    mk_rust_binary_node "onix" "x86_64-linux" ["noble-fleet-tcb"],
    mk_rust_binary_node "onix" "aarch64-linux" ["noble-fleet-tcb"],
    mk_rust_binary_node "molten" "x86_64-linux" ["noble-fleet-tcb"],
    mk_rust_binary_node "molten" "aarch64-linux" ["noble-fleet-tcb"],
    mk_rust_binary_node "kiln" "x86_64-linux" ["noble-fleet-tcb"],
    mk_rust_binary_node "kiln" "aarch64-linux" ["noble-fleet-tcb"],
    mk_rust_binary_node "mantle" "x86_64-linux" ["noble-fleet-tcb"],
    mk_rust_binary_node "mantle" "aarch64-linux" ["noble-fleet-tcb"],
    mk_rust_binary_node "onixos-rescue" "x86_64-linux" ["noble-fleet-tcb"],
    mk_rust_binary_node "onixos-rescue" "aarch64-linux" ["noble-fleet-tcb"],

    # Stage 3: OnixOS host generations (5 hosts) + chaoscontrol guest image
    mk_host_gen_node "aspen1" "x86_64-linux" "onixos/host/aspen1-inventory.ncl" "onixos/host/aspen1-catalog.lock.ncl" x86_64_rust_deps,
    mk_host_gen_node "aspen2" "x86_64-linux" "onixos/host/inventory.ncl" "onixos/host/aspen2-catalog.lock.ncl" x86_64_rust_deps,
    mk_host_gen_node "aspen3" "x86_64-linux" "onixos/host/aspen3-inventory.ncl" "onixos/host/aspen3-catalog.lock.ncl" x86_64_rust_deps,
    mk_host_gen_node "britton-desktop" "x86_64-linux" "onixos/host/britton-desktop-inventory.ncl" "onixos/host/britton-desktop-catalog.lock.ncl" x86_64_rust_deps,
    mk_host_gen_node "britton-mac-pro" "aarch64-linux" "onixos/host/britton-mac-pro-inventory.ncl" "onixos/host/britton-mac-pro-catalog.lock.ncl" aarch64_rust_deps,
    {
      id = "guest-chaoscontrol",
      stage = "guest-images",
      language = "nickel",
      system = "x86_64-linux",
      builder_route = "x86_64-linux",
      deps = [
        "noble-fleet-tcb",
        "onix-x86_64",
        "mantle-x86_64",
      ],
      early_cutoff = {
        strategy = "closure-manifest-blake3",
        key_inputs = [
          "chaoscontrol:guest-image-spec-blake3",
          "noble-fleet-tcb:npkg-v3-abi-blake3",
          "onix-x86_64:blake3",
        ],
        output_digest_kind = "blake3",
      },
      command = [
        "mantle",
        "build",
        "--state-dir",
        canonical_state_dir,
        "--p2p-offload",
        "auto",
        "--json",
        "%{canonical_recipes_dir}/chaoscontrol-guest.ncl",
      ],
      outputs = [
        "guest/chaoscontrol-x86_64.img",
        "receipt/guest-chaoscontrol.mantle-action-result-v1.json",
      ],
      action_result_schema = "mantle-action-result-v1",
      state_dir = canonical_state_dir,
    },

    # Stage 4: Rising-Tide verification & Aspen receipt emission
    mk_verify_tcb_node "x86_64-linux",
    mk_verify_tcb_node "aarch64-linux",
    {
      id = "verify-closure",
      stage = "verification",
      language = "nushell",
      system = "dual-isa",
      builder_route = "x86_64-linux",
      deps = all_generation_deps @ ["verify-tcb-x86_64", "verify-tcb-aarch64"],
      early_cutoff = {
        strategy = "receipt-digest-blake3",
        key_inputs = [
          "aspen1:closure-blake3",
          "aspen2:closure-blake3",
          "aspen3:closure-blake3",
          "britton-desktop:closure-blake3",
          "britton-mac-pro:closure-blake3",
          "chaoscontrol:guest-blake3",
          "verify-tcb-x86_64:receipt-blake3",
          "verify-tcb-aarch64:receipt-blake3",
        ],
        output_digest_kind = "blake3",
      },
      command = [
        "onix",
        "verify-closure",
        "/nix/var/onixos/profiles/system",
        "--json",
      ],
      outputs = [
        "receipt/verify-closure.rising-tide.json",
      ],
      action_result_schema = "mantle-action-result-v1",
      state_dir = canonical_state_dir,
    },
    {
      id = "repeatability-gate",
      stage = "verification",
      language = "nushell",
      system = "dual-isa",
      builder_route = "x86_64-linux",
      deps = ["verify-closure"],
      early_cutoff = {
        strategy = "receipt-digest-blake3",
        key_inputs = [
          "verify-closure:receipt-blake3",
          "mantle-action-result-v1:cross-builder-digests-blake3",
        ],
        output_digest_kind = "blake3",
      },
      command = [
        "molten",
        "rising-tide",
        "emit",
        "--state-root",
        "/var/lib/molten-fabric",
        "--repo",
        "onixcomputer/onix-core",
        "--git-rev",
        "67088770",
        "--host",
        "britton-desktop",
        "--arch",
        "x86_64-linux",
        "--generation-blake3",
        pinned_fleet_tcb_manifest_blake3,
        "--provenance",
        "deterministic_chaos_control_vm",
        "--status",
        "verified",
        "--non-claim",
        "cross-builder repeatability receipt only; does not claim live physical switch",
        "--json",
      ],
      outputs = [
        "receipt/repeatability-gate.rising-tide.json",
      ],
      action_result_schema = "mantle-action-result-v1",
      state_dir = canonical_state_dir,
    },
    {
      id = "promote-check",
      stage = "verification",
      language = "nushell",
      system = "dual-isa",
      builder_route = "x86_64-linux",
      deps = [
        "verify-tcb-x86_64",
        "verify-tcb-aarch64",
        "verify-closure",
        "repeatability-gate",
      ],
      early_cutoff = {
        strategy = "receipt-digest-blake3",
        key_inputs = [
          "verify-tcb-x86_64:receipt-blake3",
          "verify-tcb-aarch64:receipt-blake3",
          "verify-closure:receipt-blake3",
          "repeatability-gate:receipt-blake3",
        ],
        output_digest_kind = "blake3",
      },
      command = [
        "molten",
        "rising-tide",
        "promote-check",
        "--state-root",
        "/var/lib/molten-fabric",
        "--candidate-gen",
        pinned_fleet_tcb_manifest_blake3,
        "--require",
        "fresh_physical_host",
        "--require",
        "deterministic_chaos_control_vm",
        "--json",
      ],
      outputs = [
        "receipt/promote-check.rising-tide.json",
      ],
      action_result_schema = "mantle-action-result-v1",
      state_dir = canonical_state_dir,
    },
  ],
}
