# Runs service inline `tests`, validates `onixos/lib/credentials.ncl` positive
# and negative contracts, checks the inventories against the OnixOS contract,
# and runs `credentials.assert_no_dangling_credentials` across `aspen1`,
# `aspen2`, and `britton-mac-pro` full host inventories (`onixos-services` flake check).
# `onix check` evaluates only module interfaces, so these tests run here.
# Docker and zram behavior require the real replica lane;
# copied unit strings and package-name assertions do not exercise that behavior.
fun onix =>
  let credentials = import "lib/credentials.ncl" in
  let ordered = import "lib/ordered.ncl" in
  let ca_contracts = import "lib/ca-store-contracts.ncl" in
  let service_catalog = {
    amd-gpu-exporter = (import "services/amd-gpu-exporter.ncl") onix,
    amd-gpu-runtime = (import "services/amd-gpu-runtime.ncl") onix,
    antigravity-cli = (import "services/antigravity-cli.ncl") onix,
    apple-silicon-vendorfw = (import "services/apple-silicon-vendorfw.ncl") onix,
    arxiv-corpus = (import "services/arxiv-corpus.ncl") onix,
    aspen-compute-agent = (import "services/aspen-compute-agent.ncl") onix,
    aspen-direct-stream = (import "services/aspen-direct-stream.ncl") onix,
    aspen-vault = (import "services/aspen-vault.ncl") onix,
    aspen-vcs = (import "services/aspen-vcs.ncl") onix,
    aspen3-hardware = (import "services/aspen3-hardware.ncl") onix,
    audio-pipewire = (import "services/audio-pipewire.ncl") onix,
    berkeley-mono-font = (import "services/berkeley-mono-font.ncl") onix,
    binfmt-origin-bpf = (import "services/binfmt-origin-bpf.ncl") onix,
    borgbackup = (import "services/borgbackup.ncl") onix,
    britton-desktop-storage = (import "services/britton-desktop-storage.ncl") onix,
    cloud-hypervisor-host = (import "services/cloud-hypervisor-host.ncl") onix,
    cloudflare-tunnel = (import "services/cloudflare-tunnel.ncl") onix,
    diffusion-gemma = (import "services/diffusion-gemma.ncl") onix,
    docker = (import "services/docker.ncl") onix,
    fhs-compat = (import "services/fhs-compat.ncl") onix,
    gdrive-vault = (import "services/gdrive-vault.ncl") onix,
    grafana = (import "services/grafana.ncl") onix,
    greetd-niri = (import "services/greetd-niri.ncl") onix,
    harmonia = (import "services/harmonia.ncl") onix,
    home-manager-profiles = (import "services/home-manager-profiles.ncl") onix,
    homepage-dashboard = (import "services/homepage-dashboard.ncl") onix,
    host-common = (import "services/host-common.ncl") onix,
    host-extra = (import "services/host-extra.ncl") onix,
    host-policy = (import "services/host-policy.ncl") onix,
    host-tools = (import "services/host-tools.ncl") onix,
    initrd-ssh = (import "services/initrd-ssh.ncl") onix,
    iroh-fleet = (import "services/iroh-fleet.ncl") onix,
    kanata = (import "services/kanata.ncl") onix,
    kiln-aspen-ci = (import "services/kiln-aspen-ci.ncl") onix,
    kiln-factory = (import "services/kiln-factory.ncl") onix,
    kiln-fleet-agent = (import "services/kiln-fleet-agent.ncl") onix,
    kiln-fleet-cluster = (import "services/kiln-fleet-cluster.ncl") onix,
    kiln-fleet-coordinator = (import "services/kiln-fleet-coordinator.ncl") onix,
    laya = (import "services/laya.ncl") onix,
    llm-agents = (import "services/llm-agents.ncl") onix,
    loki = (import "services/loki.ncl") onix,
    mac-pro-mlx-serve = (import "services/mac-pro-mlx-serve.ncl") onix,
    mantle-ca-plane = (import "services/mantle-ca-plane.ncl") onix,
    mantle-composefs-store = (import "services/mantle-composefs-store.ncl") onix,
    mantle-daemon = (import "services/mantle-daemon.ncl") onix,
    mantle-devshell = (import "services/mantle-devshell.ncl") onix,
    mantle-dice-worker = (import "services/mantle-dice-worker.ncl") onix,
    mantle-fleet = (import "services/mantle-fleet.ncl") onix,
    mantle-home = (import "services/mantle-home.ncl") onix,
    mantle-hw-attest = (import "services/mantle-hw-attest.ncl") onix,
    mantle-provenance-lsm = (import "services/mantle-provenance-lsm.ncl") onix,
    mantle-ratchet-scheduler = (import "services/mantle-ratchet-scheduler.ncl") onix,
    mantle-wasi-runner = (import "services/mantle-wasi-runner.ncl") onix,
    matrix-synapse = (import "services/matrix-synapse.ncl") onix,
    mesh-llm = (import "services/mesh-llm.ncl") onix,
    molten-fabric = (import "services/molten-fabric.ncl") onix,
    molten-node = (import "services/molten-node.ncl") onix,
    music-assistant = (import "services/music-assistant.ncl") onix,
    niks3 = (import "services/niks3.ncl") onix,
    nix-build-farm = (import "services/nix-build-farm.ncl") onix,
    nix-builder-ssh = (import "services/nix-builder-ssh.ncl") onix,
    nix-gc = (import "services/nix-gc.ncl") onix,
    nix-signing-key = (import "services/nix-signing-key.ncl") onix,
    noble-ca-fabric = (import "services/noble-ca-fabric.ncl") onix,
    noble-execd = (import "services/noble-execd.ncl") onix,
    noble-iroh-store = (import "services/noble-iroh-store.ncl") onix,
    noble-mantle-relocate = (import "services/noble-mantle-relocate.ncl") onix,
    noble-ouroboros = (import "services/noble-ouroboros.ncl") onix,
    noble-qwen3-serve = (import "services/noble-qwen3-serve.ncl") onix,
    noble-ucm-store = (import "services/noble-ucm-store.ncl") onix,
    onix-creds-agent = (import "services/onix-creds-agent.ncl") onix,
    onix-desktop = (import "services/onix-desktop.ncl") onix,
    onixos-boot-bless = (import "services/onixos-boot-bless.ncl") onix,
    onixos-builder = (import "services/onixos-builder.ncl") onix,
    onixos-converged = (import "services/onixos-converged.ncl") onix,
    onixos-gc = (import "services/onixos-gc.ncl") onix,
    onixos-rescue-iroh = (import "services/onixos-rescue-iroh.ncl") onix,
    openssh-keys = (import "services/openssh-keys.ncl") onix,
    p2p-builder-pool = (import "services/p2p-builder-pool.ncl") onix,
    p2p-builder-pool-host = (import "services/p2p-builder-pool-host.ncl") onix,
    postgresql = (import "services/postgresql.ncl") onix,
    prometheus = (import "services/prometheus.ncl") onix,
    radicle-node = (import "services/radicle-node.ncl") onix,
    renews-iroh = (import "services/renews-iroh.ncl") onix,
    rex = (import "services/rex.ncl") onix,
    roaming-lan-bind = (import "services/roaming-lan-bind.ncl") onix,
    rustfs-celld-kache = (import "services/rustfs-celld-kache.ncl") onix,
    searxng = (import "services/searxng.ncl") onix,
    slurm = (import "services/slurm.ncl") onix,
    sshd = (import "services/sshd.ncl") onix,
    swarm-news = (import "services/swarm-news.ncl") onix,
    swarm-worker-toolchain = (import "services/swarm-worker-toolchain.ncl") onix,
    syncthing = (import "services/syncthing.ncl") onix,
    tailscale = (import "services/tailscale.ncl") onix,
    tenstorrent-p150x2 = (import "services/tenstorrent-p150x2.ncl") onix,
    tern-remote = (import "services/tern-remote.ncl") onix,
    thunderbolt-link = (import "services/thunderbolt-link.ncl") onix,
    traefik-tailnet-proxy = (import "services/traefik-tailnet-proxy.ncl") onix,
    underclass-gateway = (import "services/underclass-gateway.ncl") onix,
    users = (import "services/users.ncl") onix,
    vaultwarden = (import "services/vaultwarden.ncl") onix,
    vllm-cluster-network = (import "services/vllm-cluster-network.ncl") onix,
    wireless-iwd-bluetooth = (import "services/wireless-iwd-bluetooth.ncl") onix,
    wpa-supplicant = (import "services/wpa-supplicant.ncl") onix,
    zram = (import "services/zram.ncl") onix,
  }
  in
  let tested_services = [
    service_catalog.apple-silicon-vendorfw,
    service_catalog.arxiv-corpus,
    service_catalog.aspen-compute-agent,
    service_catalog.aspen-direct-stream,
    service_catalog.aspen-vault,
    service_catalog.aspen-vcs,
    service_catalog.aspen3-hardware,
    service_catalog.audio-pipewire,
    service_catalog.berkeley-mono-font,
    service_catalog.binfmt-origin-bpf,
    service_catalog.borgbackup,
    service_catalog.britton-desktop-storage,
    service_catalog.cloud-hypervisor-host,
    service_catalog.cloudflare-tunnel,
    service_catalog.diffusion-gemma,
    service_catalog.gdrive-vault,
    service_catalog.grafana,
    service_catalog.greetd-niri,
    service_catalog.harmonia,
    service_catalog.home-manager-profiles,
    service_catalog.homepage-dashboard,
    service_catalog.host-common,
    service_catalog.host-extra,
    service_catalog.iroh-fleet,
    service_catalog.kanata,
    service_catalog.kiln-aspen-ci,
    service_catalog.kiln-factory,
    service_catalog.kiln-fleet-agent,
    service_catalog.kiln-fleet-cluster,
    service_catalog.kiln-fleet-coordinator,
    service_catalog.laya,
    service_catalog.llm-agents,
    service_catalog.loki,
    service_catalog.mac-pro-mlx-serve,
    service_catalog.mantle-ca-plane,
    service_catalog.mantle-composefs-store,
    service_catalog.mantle-daemon,
    service_catalog.mantle-devshell,
    service_catalog.mantle-dice-worker,
    service_catalog.mantle-fleet,
    service_catalog.mantle-home,
    service_catalog.mantle-hw-attest,
    service_catalog.mantle-provenance-lsm,
    service_catalog.mantle-ratchet-scheduler,
    service_catalog.mantle-wasi-runner,
    service_catalog.matrix-synapse,
    service_catalog.mesh-llm,
    service_catalog.molten-fabric,
    service_catalog.molten-node,
    service_catalog.niks3,
    service_catalog.nix-build-farm,
    service_catalog.nix-builder-ssh,
    service_catalog.nix-gc,
    service_catalog.nix-signing-key,
    service_catalog.noble-ca-fabric,
    service_catalog.noble-execd,
    service_catalog.noble-iroh-store,
    service_catalog.noble-mantle-relocate,
    service_catalog.noble-ouroboros,
    service_catalog.noble-qwen3-serve,
    service_catalog.noble-ucm-store,
    service_catalog.onix-creds-agent,
    service_catalog.onix-desktop,
    service_catalog.onixos-boot-bless,
    service_catalog.onixos-builder,
    service_catalog.onixos-converged,
    service_catalog.onixos-gc,
    service_catalog.onixos-rescue-iroh,
    service_catalog.openssh-keys,
    service_catalog.p2p-builder-pool,
    service_catalog.p2p-builder-pool-host,
    service_catalog.postgresql,
    service_catalog.prometheus,
    service_catalog.radicle-node,
    service_catalog.renews-iroh,
    service_catalog.rex,
    service_catalog.roaming-lan-bind,
    service_catalog.rustfs-celld-kache,
    service_catalog.searxng,
    service_catalog.slurm,
    service_catalog.sshd,
    service_catalog.swarm-news,
    service_catalog.swarm-worker-toolchain,
    service_catalog.syncthing,
    service_catalog.tailscale,
    service_catalog.tenstorrent-p150x2,
    service_catalog.tern-remote,
    service_catalog.thunderbolt-link,
    service_catalog.traefik-tailnet-proxy,
    service_catalog.underclass-gateway,
    service_catalog.users,
    service_catalog.vaultwarden,
    service_catalog.wireless-iwd-bluetooth,
    service_catalog.wpa-supplicant,
  ]
  in
  let role_tag = fun name =>
    name
    |> match {
      "host" => 'host,
      "worker" => 'worker,
      "controller" => 'controller,
      "server" => 'server,
      "client" => 'client,
      "peer" => 'peer,
      "default" => 'default,
      "exporter" => 'exporter,
      _ => std.fail_with "onixos/tests.ncl: unsupported role tag '%{name}'",
    }
  in
  let placement_matches_machine = fun machine_name machine_tags placement =>
    let by_machines =
      if !(std.record.has_field "machines" placement) then
        false
      else if std.is_array placement.machines then
        std.array.elem machine_name placement.machines
      else if std.is_record placement.machines then
        std.record.has_field machine_name placement.machines
      else
        false
    in
    let by_tags =
      if std.record.has_field "tags" placement && std.is_array placement.tags then
        placement.tags |> std.array.any (fun tag => std.array.elem tag machine_tags)
      else
        false
    in
    by_machines || by_tags
  in
  let merge_artifacts = fun left right =>
    right
    |> std.record.fields
    |> std.array.fold_left
      (fun acc art =>
        let r_decl = std.record.get art right in
        if std.record.has_field art acc then
          let l_decl = std.record.get art acc in
          let merged_files =
            r_decl.files
            |> std.record.fields
            |> std.array.fold_left
              (fun f_acc fname =>
                if std.record.has_field fname f_acc then
                  f_acc
                else
                  f_acc & std.record.from_array [{ field = fname, value = std.record.get fname r_decl.files }]
              )
              l_decl.files
          in
          std.record.update art (std.record.update "files" merged_files l_decl) acc
        else
          acc & std.record.from_array [{ field = art, value = r_decl }]
      )
      left
  in
  let merge_units = fun left right =>
    right
    |> std.record.fields
    |> std.array.fold_left
      (fun acc unit_name =>
        if std.record.has_field unit_name acc then
          acc
        else
          acc & std.record.from_array [{ field = unit_name, value = std.record.get unit_name right }]
      )
      left
  in
  let pkg_key = fun spec =>
    let lhs = std.array.first (std.string.split "=" spec) in
    let parts = std.string.split "." lhs in
    std.array.last parts
  in
  let mock_pkgs_for = fun mod =>
    let pkg_names =
      if std.record.has_field "packages" mod.interface then
        mod.interface.packages
      else
        []
    in
    let host_pkg_names =
      if std.record.has_field "host_packages" mod.interface then
        mod.interface.host_packages
      else
        []
    in
    let base_keys = pkg_names |> std.array.map pkg_key in
    let all_keys =
      base_keys
      @ (
        host_pkg_names
        |> std.array.map pkg_key
        |> std.array.filter (fun k => !(std.array.elem k base_keys))
      )
    in
    all_keys
    |> std.array.map (fun key =>
      {
        field = key,
        value = "/nix/store/00000000000000000000000000000000-%{key}",
      }
    )
    |> std.record.from_array
  in
  let allowed_host_user_fields = [
    "authorized_keys",
    "create_home",
    "description",
    "extra_groups",
    "group",
    "hashed_password",
    "hashed_password_file",
    "home",
    "shell",
    "uid",
  ]
  in
  let validate_host_user_record = fun context user_name user_def =>
    if !(std.is_record user_def) then
      'Error { message = "%{context}: host.users.'%{user_name}' must be a record" }
    else if std.record.has_field "groups" user_def then
      'Error {
        message = "%{context}: host.users.'%{user_name}' uses disallowed field 'groups'; use 'extra_groups' per lib/host.ncl User contract",
      }
    else
      let unknown_fields =
        std.record.fields user_def
        |> std.array.filter (fun f => !(std.array.elem f allowed_host_user_fields))
      in
      if std.array.length unknown_fields > 0 then
        'Error {
          message = "%{context}: host.users.'%{user_name}' has unknown User contract field(s): %{std.string.join ", " unknown_fields}",
        }
      else if !(std.record.has_field "group" user_def) then
        'Error {
          message = "%{context}: host.users.'%{user_name}' is missing required field 'group'",
        }
      else if !(std.is_string user_def.group) || std.string.length user_def.group == 0 then
        'Error {
          message = "%{context}: host.users.'%{user_name}'.group must be a non-empty String",
        }
      else if std.record.has_field "uid" user_def
      && (!(std.is_number user_def.uid) || user_def.uid < 0 || !(std.number.is_integer user_def.uid)) then
        'Error {
          message = "%{context}: host.users.'%{user_name}'.uid must be a non-negative integer",
        }
      else if std.record.has_field "extra_groups" user_def
      && (!(std.is_array user_def.extra_groups) || !(std.array.all std.is_string user_def.extra_groups)) then
        'Error {
          message = "%{context}: host.users.'%{user_name}'.extra_groups must be an Array String",
        }
      else if std.record.has_field "description" user_def && !(std.is_string user_def.description) then
        'Error {
          message = "%{context}: host.users.'%{user_name}'.description must be a String",
        }
      else if std.record.has_field "home" user_def && !(std.is_string user_def.home) then
        'Error {
          message = "%{context}: host.users.'%{user_name}'.home must be a String",
        }
      else if std.record.has_field "shell" user_def && !(std.is_string user_def.shell) then
        'Error {
          message = "%{context}: host.users.'%{user_name}'.shell must be a String",
        }
      else if std.record.has_field "hashed_password" user_def && !(std.is_string user_def.hashed_password) then
        'Error {
          message = "%{context}: host.users.'%{user_name}'.hashed_password must be a String",
        }
      else if std.record.has_field "hashed_password_file" user_def
      && (!(std.is_string user_def.hashed_password_file)
      || std.string.length user_def.hashed_password_file <= 1
      || std.string.substring 0 1 user_def.hashed_password_file != "/") then
        'Error {
          message = "%{context}: host.users.'%{user_name}'.hashed_password_file must be a non-empty absolute path String starting with '/'",
        }
      else if std.record.has_field "authorized_keys" user_def
      && (!(std.is_array user_def.authorized_keys) || !(std.array.all std.is_string user_def.authorized_keys)) then
        'Error {
          message = "%{context}: host.users.'%{user_name}'.authorized_keys must be an Array String",
        }
      else if std.record.has_field "create_home" user_def && !(std.is_bool user_def.create_home) then
        'Error {
          message = "%{context}: host.users.'%{user_name}'.create_home must be a Bool",
        }
      else
        'Ok
  in
  let audit_host_inventory = fun target_machine inv =>
    let machine = std.record.get target_machine inv.machines in
    let machine_tags = if std.record.has_field "tags" machine then machine.tags else [] in
    let evaluated_entries =
      inv.instances
      |> std.record.fields
      |> std.array.sort std.string.compare
      |> std.array.flat_map (fun inst_name =>
        let inst_def = std.record.get inst_name inv.instances in
        if !(std.record.has_field inst_def.service service_catalog) then
          []
        else
          let mod = std.record.get inst_def.service service_catalog in
          let mock_pkgs = mock_pkgs_for mod in
          inst_def.roles
          |> std.record.fields
          |> std.array.sort std.string.compare
          |> std.array.flat_map (fun r_name =>
            let placement = std.record.get r_name inst_def.roles in
            if !(placement_matches_machine target_machine machine_tags placement) then
              []
            else
              let role_defaults = std.record.get r_name mod.interface.roles in
              let role_settings =
                if std.record.has_field "settings" placement then
                  placement.settings
                else
                  {}
              in
              let machine_settings =
                if std.record.has_field "machines" placement
                && std.is_record placement.machines
                && std.record.has_field target_machine placement.machines
                && std.record.has_field "settings" (std.record.get target_machine placement.machines) then
                  (std.record.get target_machine placement.machines).settings
                else
                  {}
              in
              let raw_args =
                (
                  onix.testing.mock_args {
                    service = inst_def.service,
                    role_name = role_tag r_name,
                    instance_name = inst_name,
                    machine_name = target_machine,
                    settings = role_defaults & role_settings & machine_settings,
                    packages = mock_pkgs,
                  }
                )
                & {
                  inventory | force = inv,
                  instance | force = inst_def,
                }
              in
              let result = mod.impl raw_args in
              [
                {
                  context = "%{target_machine}/%{inst_name} (%{inst_def.service}:%{r_name})",
                  output = result.output,
                },
              ]
          )
      )
    in
    let evaluated = evaluated_entries |> std.array.map (fun e => e.output) in
    let user_checks =
      evaluated_entries
      |> std.array.flat_map (fun entry =>
        if std.record.has_field "host" entry.output && std.record.has_field "users" entry.output.host then
          entry.output.host.users
          |> std.record.fields
          |> std.array.map (fun uname =>
            let udef = std.record.get uname entry.output.host.users in
            validate_host_user_record entry.context uname udef
            |> match {
              'Ok => true,
              'Error e => std.fail_with e.message,
            }
          )
        else
          []
      )
    in
    let merged =
      evaluated
      |> std.array.fold_left
        (fun acc out =>
          let next_units =
            if std.record.has_field "host" out && std.record.has_field "units" out.host then
              merge_units acc.units out.host.units
            else
              acc.units
          in
          let next_artifacts =
            if std.record.has_field "artifacts" out then
              merge_artifacts acc.artifacts out.artifacts
            else
              acc.artifacts
          in
          {
            units = next_units,
            artifacts = next_artifacts,
          }
        )
        { units = {}, artifacts = {} }
    in
    let artifact_file_count =
      merged.artifacts
      |> std.record.values
      |> std.array.map (fun decl => std.array.length (std.record.fields decl.files))
      |> std.array.fold_left (fun a b => a + b) 0
    in
    {
      machine = target_machine,
      audited_service_outputs = std.array.length evaluated,
      audited_units = std.array.length (std.record.fields merged.units),
      audited_artifacts = std.array.length (std.record.fields merged.artifacts),
      audited_artifact_files = artifact_file_count,
      audited_host_users = std.array.length user_checks,
      host_users_valid = std.array.all (fun ok => ok) user_checks,
      passed = credentials.assert_no_dangling_credentials merged,
      merged_output | not_exported = merged,
    }
  in
  let credentials_tests =
    let valid_ref = { artifact = "vaultwarden-brittonr-vault", file = "admin_token" } in
    let shared_env_ref = { scope = 'shared, artifact = "searxng-shared", file = "env-file" } in
    let public_ref = { artifact = "radicle-node-radicle-forge-bootstrap", file = "node-public-key", format = 'public } in
    let legacy_share_ref = { artifact = "kiln-fleet-cluster-key", file = "cluster.key", share = true } in
    let lc_binding = credentials.load_credential "admin_token" valid_ref in
    let ef_binding = credentials.env_file shared_env_ref in
    let pub_binding = credentials.load_credential "node-pub" public_ref in
    let share_binding = credentials.load_credential "cluster-key" legacy_share_ref in
    let sock_default_empty = credentials.load_socket "api-token" "" in
    let sock_default_null = credentials.load_socket "api-token" null in
    let sock_custom = credentials.load_socket "api-token" "/run/custom-creds/agent.sock" in
    let collected = credentials.collect_artifacts onix [lc_binding, ef_binding, pub_binding, share_binding] in
    let valid_host_output = {
      host.units."example.service".sections.Service = {
        LoadCredential = [lc_binding.directive, pub_binding.directive, share_binding.directive, sock_default_empty],
        EnvironmentFile = [ef_binding.directive, "/etc/example/static.env"],
      },
      artifacts = collected,
    }
    in
    let bridged =
      credentials.from_paths
        onix
        [
          { path = "/run/artifacts/harmonia-key/key", secret = true },
          { path = "/var/lib/cloudflared/aspen1-services.json", secret = true },
        ]
    in
    let dangling_lc_output = {
      host.units."broken.service".sections.Service = {
        LoadCredential = ["admin_token:/run/artifacts/missing-artifact/admin_token"],
      },
      artifacts = {},
    }
    in
    let dangling_ef_output = {
      host.units."broken-env.service".sections.Service = {
        EnvironmentFile = ["-/run/artifacts/missing-env/env-file"],
      },
      artifacts = {},
    }
    in
    let dangling_text_output = {
      host.units."broken-text.service".text = "[Service]\nLoadCredential=key:/run/artifacts/text-missing/key\n",
      artifacts = {},
    }
    in
    let raw_vars_lc_output = {
      host.units."legacy-lc.service".sections.Service = {
        LoadCredential = ["sign-key-0:/run/secrets/vars/nix-signing-key/key"],
      },
      artifacts = {},
    }
    in
    let raw_vars_ef_output = {
      host.units."legacy-ef.service".sections.Service = {
        EnvironmentFile = ["/run/secrets/vars/searxng/env-file"],
      },
      artifacts = {},
    }
    in
    let raw_secrets_output = {
      host.units."legacy-secrets.service".sections.Service = {
        LoadCredential = ["admin_token:/run/secrets/vaultwarden/admin_token"],
      },
      artifacts = {},
    }
    in
    let traversal_output = {
      host.units."traversal.service".sections.Service = {
        LoadCredential = ["escape:/run/artifacts/../etc/shadow"],
      },
      artifacts = {},
    }
    in
    [
      # Positive: valid SecretRef emits runtime_path, LoadCredential=, EnvironmentFile=, and output.artifacts
      credentials.runtime_path valid_ref == "/run/artifacts/vaultwarden-brittonr-vault/admin_token",
      lc_binding.directive == "admin_token:/run/artifacts/vaultwarden-brittonr-vault/admin_token",
      ef_binding.directive == "/run/artifacts/searxng-shared/env-file",
      collected."vaultwarden-brittonr-vault".files.admin_token.secret == true,
      collected."searxng-shared".shared == true,
      collected."searxng-shared".files."env-file".secret == true,
      collected."radicle-node-radicle-forge-bootstrap".files."node-public-key".secret == false,
      collected."kiln-fleet-cluster-key".shared == true,
      credentials.assert_no_dangling_credentials valid_host_output,

      # Positive: Phase 2 AF_UNIX credential socket helper
      sock_default_empty == "api-token:/run/onix-creds/socket",
      sock_default_null == "api-token:/run/onix-creds/socket",
      sock_custom == "api-token:/run/custom-creds/agent.sock",

      # Positive: backward-compatible from_paths bridge
      bridged.artifacts."harmonia-key".files.key.secret == true,
      !(std.record.has_field "cloudflared" bridged.artifacts),

      # Negative: undeclared /run/artifacts/... fails the guard
      onix.testing.assert_error_contains (credentials.audit_credentials dangling_lc_output) "undeclared artifact 'missing-artifact/admin_token'",
      onix.testing.assert_error_contains (credentials.audit_credentials dangling_ef_output) "undeclared artifact 'missing-env/env-file'",
      onix.testing.assert_error_contains (credentials.audit_credentials dangling_text_output) "undeclared artifact 'text-missing/key'",

      # Negative: raw /run/secrets/vars/... and /run/secrets/... fail the guard & path validator
      onix.testing.assert_error_contains (credentials.audit_credentials raw_vars_lc_output) "forbidden raw /run/secrets path",
      onix.testing.assert_error_contains (credentials.audit_credentials raw_vars_ef_output) "forbidden raw /run/secrets path",
      onix.testing.assert_error_contains (credentials.audit_credentials raw_secrets_output) "forbidden raw /run/secrets path",
      onix.testing.assert_error_contains (credentials.validate_secret_path "test" "/run/secrets/vars/nix-signing-key/key") "/run/secrets",
      onix.testing.assert_error_contains (credentials.validate_secret_path "test" "/run/secrets/vaultwarden/admin_token") "/run/secrets",

      # Negative: path traversal `..`, leading `/`, and empty segments rejected
      onix.testing.assert_error_contains (credentials.validate_secret_ref { artifact = "../etc", file = "passwd" }) "SecretRef.artifact",
      onix.testing.assert_error_contains (credentials.validate_secret_ref { artifact = "ok", file = "../passwd" }) "SecretRef.file",
      onix.testing.assert_error_contains (credentials.validate_secret_ref { artifact = "/leading", file = "ok" }) "SecretRef.artifact",
      onix.testing.assert_error_contains (credentials.validate_secret_ref { artifact = "ok", file = "/leading" }) "SecretRef.file",
      onix.testing.assert_error_contains (credentials.validate_secret_ref { artifact = "", file = "ok" }) "SecretRef.artifact",
      onix.testing.assert_error_contains (credentials.validate_secret_ref { artifact = "ok", file = "" }) "SecretRef.file",
      onix.testing.assert_error_contains (credentials.validate_secret_path "test" "/run/artifacts/foo/../bar") "path traversal '..'",
      onix.testing.assert_error_contains (credentials.audit_credentials traversal_output) "path traversal",

      # Positive: Wave 19 mode-aware helpers ('artifact vs 'socket) + zero-clan-vars guard
      (credentials.bind_credential 'artifact credentials.default_socket_path "admin_token" valid_ref).directive
      == "admin_token:/run/artifacts/vaultwarden-brittonr-vault/admin_token",
      (credentials.bind_credential 'socket credentials.default_socket_path "admin_token" valid_ref).directive
      == "admin_token:/run/onix-creds/socket",
      !(std.record.has_field "artifact_entry" (credentials.bind_credential 'socket credentials.default_socket_path "admin_token" valid_ref)),
      (credentials.bind_env_credential 'artifact credentials.default_socket_path "searx-env" shared_env_ref).kind == 'env_file,
      (credentials.bind_env_credential 'artifact credentials.default_socket_path "searx-env" shared_env_ref).directive
      == "/run/artifacts/searxng-shared/env-file",
      (credentials.bind_env_credential 'socket credentials.default_socket_path "searx-env" shared_env_ref).kind == 'load_credential,
      (credentials.bind_env_credential 'socket credentials.default_socket_path "searx-env" shared_env_ref).directive
      == "searx-env:/run/onix-creds/socket",
      (credentials.socket_unit_ordering 'artifact ["network-online.target"] ["network-online.target"]).After == ["network-online.target"],
      (credentials.socket_unit_ordering 'socket ["network-online.target"] ["network-online.target"]).After
      == ["network-online.target", "onix-creds-agent.socket"],
      (credentials.socket_unit_ordering 'socket ["network-online.target"] ["network-online.target"]).Wants
      == ["network-online.target", "onix-creds-agent.socket"],
      credentials.collect_artifacts_for_mode 'socket onix [lc_binding, ef_binding] == {},
      credentials.output_artifacts_for_mode 'socket onix [{ path = "/run/artifacts/harmonia-key/key", secret = true }] == {},
      credentials.assert_zero_clan_vars {
        host.units."clean-socket.service".sections = {
          Unit = {
            After = ["network-online.target", "onix-creds-agent.socket"],
            Wants = ["network-online.target", "onix-creds-agent.socket"],
          },
          Service = {
            LoadCredential = ["admin_token:/run/onix-creds/socket"],
            InaccessiblePaths = ["/run/secrets"],
          },
        },
      },

      # Negative: assert_zero_clan_vars rejects non-empty artifacts and /run/artifacts/ or /run/secrets/ unit refs
      onix.testing.assert_error_contains (credentials.audit_zero_clan_vars valid_host_output) "output.artifacts must be empty",
      onix.testing.assert_error_contains
        (
          credentials.audit_zero_clan_vars {
            host.units."leaky-bind.service".sections.Service = {
              BindReadOnlyPaths = ["/run/artifacts/radicle/pub:/var/lib/radicle/keys/radicle.pub"],
            },
          }
        )
        "forbidden Clan vars/artifact path",
      onix.testing.assert_error_contains
        (
          credentials.audit_zero_clan_vars {
            host.units."leaky-secret.service".sections.Service = {
              Environment = ["KEY_FILE=/run/secrets/vars/foo/key"],
            },
          }
        )
        "forbidden Clan vars/artifact path",
    ]
    |> std.test.assert_all
  in
  let credential_source_adt_tests =
    let art_src | credentials.CredentialSource =
      'Artifact {
        artifact = "vaultwarden-brittonr-vault",
        file = "admin_token",
      }
    in
    let art_named_src | credentials.CredentialSource =
      'Artifact {
        artifact = "aspen-vault",
        file = "kek.key",
        credential = "kek",
        scope = 'shared,
      }
    in
    let sock_default_src | credentials.CredentialSource =
      'Socket {
        credential = "admin_token",
      }
    in
    let sock_custom_src | credentials.CredentialSource =
      'Socket {
        credential = "api-token",
        socket = "/run/custom-creds/agent.sock",
      }
    in
    let local_src | credentials.CredentialSource =
      'LocalFile {
        credential = "kek",
        path = "/var/lib/aspen-vault/kek.key",
      }
    in
    let b_art = credentials.bind_source onix art_src in
    let b_art_named = credentials.bind_source onix art_named_src in
    let b_sock_def = credentials.bind_source onix sock_default_src in
    let b_sock_custom = credentials.bind_source onix sock_custom_src in
    let b_local = credentials.bind_source onix local_src in
    # Keyed CredentialSource map merging across modules via `&` + per-key override
    let base_module_sources = {
      admin_token | default = 'Artifact {
        artifact = "vaultwarden-brittonr-vault",
        file = "admin_token",
      },
      kek | default = 'LocalFile {
        credential = "kek",
        path = "/var/lib/aspen-vault/kek.key",
      },
    }
    in
    let override_module_sources = {
      admin_token = 'Socket { credential = "admin_token" },
    }
    in
    let base_bound = credentials.bind_sources onix base_module_sources in
    let flipped_bound = credentials.bind_sources onix (base_module_sources & override_module_sources) in
    let flipped_ordering =
      credentials.socket_unit_ordering
        (if flipped_bound.needs_socket_unit then 'socket else 'artifact)
        ["network-online.target"]
        ["network-online.target"]
    in
    let flipped_host_output = {
      host.units."flipped-vault.service".sections = {
        Unit = {
          After = flipped_ordering.After,
          Wants = flipped_ordering.Wants,
        },
        Service = {
          LoadCredential = flipped_bound.load_credentials,
          InaccessiblePaths = ["/run/secrets"],
        },
      },
    }
    in
    let multi_artifact_bound =
      credentials.bind_sources
        onix
        {
          kek = 'Artifact { artifact = "aspen-vault", file = "kek.key", credential = "kek" },
          iroh = 'Artifact { artifact = "aspen-vault", file = "iroh.key", credential = "iroh-key" },
        }
    in
    [
      # Positive: all 3 CredentialSource ADT variants
      b_art.load_credential == "admin_token:/run/artifacts/vaultwarden-brittonr-vault/admin_token",
      b_art.needs_socket_unit == false,
      b_art.artifacts."vaultwarden-brittonr-vault".files.admin_token.secret == true,
      b_art_named.load_credential == "kek:/run/artifacts/aspen-vault/kek.key",
      b_art_named.needs_socket_unit == false,
      b_art_named.artifacts."aspen-vault".shared == true,
      b_art_named.artifacts."aspen-vault".files."kek.key".secret == true,
      b_sock_def.load_credential == "admin_token:/run/onix-creds/socket",
      b_sock_def.needs_socket_unit == true,
      b_sock_def.artifacts == {},
      b_sock_custom.load_credential == "api-token:/run/custom-creds/agent.sock",
      b_sock_custom.needs_socket_unit == true,
      b_sock_custom.artifacts == {},
      b_local.load_credential == "kek:/var/lib/aspen-vault/kek.key",
      b_local.needs_socket_unit == false,
      b_local.artifacts == {},

      # Positive: keyed record merging & per-key override ('Artifact -> 'Socket) via `&`
      base_bound.load_credentials == [
        "admin_token:/run/artifacts/vaultwarden-brittonr-vault/admin_token",
        "kek:/var/lib/aspen-vault/kek.key",
      ],
      base_bound.needs_socket_unit == false,
      std.record.has_field "vaultwarden-brittonr-vault" base_bound.artifacts,
      flipped_bound.load_credentials == [
        "admin_token:/run/onix-creds/socket",
        "kek:/var/lib/aspen-vault/kek.key",
      ],
      flipped_bound.needs_socket_unit == true,
      flipped_bound.artifacts == {},
      flipped_ordering.After == ["network-online.target", "onix-creds-agent.socket"],
      flipped_ordering.Wants == ["network-online.target", "onix-creds-agent.socket"],
      credentials.assert_no_dangling_credentials flipped_host_output,
      credentials.assert_zero_clan_vars flipped_host_output,

      # Positive: multiple 'Artifact sources under same artifact directory merge files cleanly
      multi_artifact_bound.load_credentials == [
        "iroh-key:/run/artifacts/aspen-vault/iroh.key",
        "kek:/run/artifacts/aspen-vault/kek.key",
      ],
      multi_artifact_bound.needs_socket_unit == false,
      multi_artifact_bound.artifacts."aspen-vault".files."kek.key".secret == true,
      multi_artifact_bound.artifacts."aspen-vault".files."iroh.key".secret == true,

      # Negative: illegal CredentialSource states rejected
      onix.testing.assert_ok (credentials.validate_credential_source art_src),
      onix.testing.assert_ok (credentials.validate_credential_source sock_default_src),
      onix.testing.assert_ok (credentials.validate_credential_source local_src),
      onix.testing.assert_error_contains
        (credentials.validate_credential_source ('LocalFile { credential = "kek", path = "/nix/store/aaaa-kek.key" }))
        "/nix/store",
      onix.testing.assert_error_contains
        (credentials.validate_credential_source ('LocalFile { credential = "kek", path = "/run/secrets/vaultwarden/admin_token" }))
        "/run/secrets",
      onix.testing.assert_error_contains
        (credentials.validate_credential_source ('LocalFile { credential = "kek", path = "/run/artifacts/aspen-vault/kek.key" }))
        "'Artifact CredentialSource variant",
      onix.testing.assert_error_contains
        (credentials.validate_credential_source ('LocalFile { credential = "kek", path = "/var/lib/../etc/shadow" }))
        "path traversal",
      onix.testing.assert_error_contains
        (credentials.validate_credential_source ('Socket { credential = "tok", socket = "/nix/store/aaaa-sock" }))
        "/nix/store",
      onix.testing.assert_error_contains
        (credentials.validate_credential_source ('Socket { credential = "tok", socket = "/run/secrets/agent.sock" }))
        "/run/secrets",
      onix.testing.assert_error_contains
        (credentials.validate_credential_source ('Socket { credential = "tok", socket = "" }))
        "absolute path",
      onix.testing.assert_error_contains
        (credentials.validate_credential_source ('Artifact { artifact = "../escape", file = "key" }))
        "SecretRef.artifact",
      onix.testing.assert_error_contains
        (credentials.validate_credential_source ('Inline { secret = "deadbeef" }))
        "'Artifact",
      onix.testing.assert_error_contains
        (credentials.validate_credential_source "raw-path-string")
        "'Artifact",
    ]
    |> std.test.assert_all
  in
  let ordered_map_tests =
    let module_a = {
      zeta = { order = 10, value = "z-item" },
      alpha = { order = 10, value | default = "a-base" },
      mid = { order = 10, value = "m-item" },
      legacy = { order = 5, value = "legacy-item" },
      late = { order | default = 50, value = "promoted-item" },
      tail_b = { value = "default-order-b" },
      tail_a = { value = "default-order-a" },
    }
    in
    let module_b = {
      alpha = { value = "a-override" },
      legacy = { enable = false },
      late = { order = 5 },
      first = { order = 1, value = "first-item" },
    }
    in
    let merged_map = module_a & module_b in
    let resolved_values = ordered.resolve_ordered_map merged_map in
    let resolved_keys = ordered.resolve_ordered_keys merged_map in
    let resolved_entries = ordered.resolve_ordered_entries merged_map in
    let typed_creds_map | ordered.OrderedMapOf credentials.CredentialSource = {
      iroh = {
        order = 20,
        value = 'Socket { credential = "iroh-key" },
      },
      kek = {
        order = 10,
        value = 'LocalFile { credential = "kek", path = "/var/lib/aspen-vault/kek.key" },
      },
      retired = {
        order = 1,
        enable = false,
        value = 'Artifact { artifact = "old", file = "unused" },
      },
    }
    in
    let resolved_cred_sources = ordered.resolve_ordered_map typed_creds_map in
    [
      # Positive: 2-module merge, key-level override, key-level disable (enable = false),
      # and deterministic (order, key) tie-breaking
      resolved_values == [
        "first-item",
        "promoted-item",
        "a-override",
        "m-item",
        "z-item",
        "default-order-a",
        "default-order-b",
      ],
      resolved_keys == ["first", "late", "alpha", "mid", "zeta", "tail_a", "tail_b"],
      std.array.length resolved_entries == 7,
      (std.array.at 0 resolved_entries) == { key = "first", order = 1, value = "first-item" },
      (std.array.at 2 resolved_entries) == { key = "alpha", order = 10, value = "a-override" },
      (std.array.at 5 resolved_entries) == { key = "tail_a", order = 100, value = "default-order-a" },
      # Re-export parity through credentials.ncl
      credentials.resolve_ordered_map merged_map == resolved_values,
      credentials.resolve_ordered_keys merged_map == resolved_keys,
      # Typed OrderedMapOf CredentialSource resolves enabled sources in deterministic order
      std.array.length resolved_cred_sources == 2,
      (credentials.bind_source onix (std.array.at 0 resolved_cred_sources)).load_credential
      == "kek:/var/lib/aspen-vault/kek.key",
      (credentials.bind_source onix (std.array.at 1 resolved_cred_sources)).load_credential
      == "iroh-key:/run/onix-creds/socket",
      # Negative: invalid OrderedMap shapes rejected
      onix.testing.assert_ok (ordered.validate_ordered_map merged_map),
      onix.testing.assert_error_contains (ordered.validate_ordered_map "not-a-record") "must be a record",
      onix.testing.assert_error_contains (ordered.validate_ordered_map { bad = { order = 1 } }) "missing required field 'value'",
      onix.testing.assert_error_contains (ordered.validate_ordered_map { bad = { order = "ten", value = "x" } }) "order must be a Number",
      onix.testing.assert_error_contains (ordered.validate_ordered_map { bad = { enable = "no", value = "x" } }) "enable must be a Bool",
    ]
    |> std.test.assert_all
  in
  let eval_service = fun svc_name r_tag target_machine inst_name overrides =>
    let mod = std.record.get svc_name service_catalog in
    let mock_pkgs = mock_pkgs_for mod in
    let role_defaults = std.record.get (std.to_string r_tag) mod.interface.roles in
    (
      mod.impl (
        onix.testing.mock_args {
          service = svc_name,
          role_name = r_tag,
          instance_name = inst_name,
          machine_name = target_machine,
          settings = role_defaults & overrides,
          packages = mock_pkgs,
        }
      )
    ).output
  in
  let check_socket_unit = fun out unit_name expected_cred =>
    let unit = std.record.get unit_name out.host.units in
    let after_list =
      if std.is_array unit.sections.Unit.After then
        unit.sections.Unit.After
      else
        [unit.sections.Unit.After]
    in
    let wants_list =
      if std.is_array unit.sections.Unit.Wants then
        unit.sections.Unit.Wants
      else
        [unit.sections.Unit.Wants]
    in
    let has_artifacts =
      std.record.has_field "artifacts" out
      && std.array.length (std.record.fields out.artifacts) > 0
    in
    std.array.elem expected_cred unit.sections.Service.LoadCredential
    && std.array.elem "onix-creds-agent.socket" after_list
    && std.array.elem "onix-creds-agent.socket" wants_list
    && !has_artifacts
    && credentials.assert_no_dangling_credentials out
    && credentials.assert_zero_clan_vars out
  in
  let socket_mode_tests =
    let vaultwarden_sock =
      eval_service
        "vaultwarden"
        'host
        "aspen1"
        "brittonr-vault"
        {
          credentials_mode | force = 'socket,
          extra_environment_files | force = ["/run/artifacts/vaultwarden-smtp/smtp.env"],
        }
    in
    let harmonia_sock =
      eval_service
        "harmonia"
        'host
        "aspen1"
        "harmonia"
        {
          credentials_mode | force = 'socket,
          lan_interface = "enp191s0",
        }
    in
    let harmonia_custom_sock =
      eval_service
        "harmonia"
        'host
        "aspen1"
        "harmonia"
        {
          credentials_mode | force = 'socket,
          credentials_socket | force = "/run/custom-creds/agent.sock",
        }
    in
    let swarm_news_sock =
      eval_service
        "swarm-news"
        'host
        "aspen1"
        "swarm-news"
        {
          credentials_mode | force = 'socket,
        }
    in
    let kiln_cluster_sock =
      eval_service
        "kiln-fleet-cluster"
        'host
        "aspen1"
        "kiln-fleet-cluster"
        {
          credentials_mode | force = 'socket,
        }
    in
    let kiln_agent_sock =
      eval_service
        "kiln-fleet-agent"
        'host
        "aspen2"
        "kiln-fleet-agent"
        {
          credentials_mode | force = 'socket,
          iroh_key_file | force = "/run/artifacts/kiln-fleet/iroh-secret.key",
        }
    in
    let cloudflare_sock =
      eval_service
        "cloudflare-tunnel"
        'host
        "aspen1"
        "cloudflare-tunnel"
        {
          credentials_mode | force = 'socket,
          tunnel_name = "aspen1-services",
          setup_enable | force = true,
          api_token_file = "/run/artifacts/cloudflare-cloudflare-brittonr/api_token",
        }
    in
    let radicle_sock =
      eval_service
        "radicle-node"
        'host
        "aspen1"
        "radicle-node"
        {
          credentials_mode | force = 'socket,
        }
    in
    let renews_sock =
      eval_service
        "renews-iroh"
        'host
        "aspen1"
        "renews-iroh"
        {
          credentials_mode | force = 'socket,
          secret_key_file = "/run/artifacts/renews-iroh/iroh-key",
        }
    in
    let matrix_sock =
      eval_service
        "matrix-synapse"
        'host
        "aspen1"
        "matrix-synapse"
        {
          credentials_mode | force = 'socket,
          extra_config_files | force = ["/run/artifacts/matrix-synapse/extra-secrets.yaml"],
        }
    in
    let searxng_sock =
      eval_service
        "searxng"
        'host
        "aspen1"
        "searxng-aspen1"
        {
          credentials_mode | force = 'socket,
          enable_kagi | force = true,
          kagi_env_file = "/run/artifacts/searxng-searxng-aspen1-kagi/env-file",
          enable_tidal | force = true,
          tidal_env_file = "/run/artifacts/searxng-searxng-aspen1-tidal/env-file",
        }
    in
    let gdrive_sock =
      eval_service
        "gdrive-vault"
        'host
        "aspen1"
        "gdrive-vault"
        {
          credentials_mode | force = 'socket,
          s3_enable | force = true,
          backup_jobs | force = {
            "gdrive-backup-primary" = {
              remote_name = "google-drive",
              repo_prefix = "Onix-Restic-Fleet",
              rclone_conf_path = "/run/artifacts/gdrive-backup-primary/rclone-conf",
              restic_password_path = "/run/artifacts/gdrive-backup-primary/restic-password",
              paths = ["/var/lib/vaultwarden"],
            },
          },
        }
    in
    let slurm_sock =
      eval_service
        "slurm"
        'worker
        "aspen1"
        "slurm"
        {
          credentials_mode | force = 'socket,
          munge_key_credential_path = "/run/artifacts/slurm-munge-key/munge.key",
        }
    in
    let mlx_sock =
      eval_service
        "mac-pro-mlx-serve"
        'host
        "britton-mac-pro"
        "mac-pro-mlx-serve"
        {
          credentials_mode | force = 'socket,
          environment_file | force = "/run/artifacts/mlx-serve/override.env",
        }
    in
    let wpa_sock =
      eval_service
        "wpa-supplicant"
        'host
        "britton-mac-pro"
        "wpa-supplicant-wld0"
        {
          credentials_mode | force = 'socket,
          config_path | force = "/run/artifacts/backup-wifi/wpa_supplicant.conf",
        }
    in
    let users_art =
      eval_service
        "users"
        'default
        "britton-mac-pro"
        "user-brittonr"
        {
          user = "brittonr",
          uid = 1555,
          group = "brittonr",
          credentials_mode | force = 'artifact,
        }
    in
    let users_sock =
      eval_service
        "users"
        'default
        "britton-mac-pro"
        "user-brittonr"
        {
          user = "brittonr",
          uid = 1555,
          group = "brittonr",
          credentials_mode | force = 'socket,
        }
    in
    let tailscale_art =
      eval_service
        "tailscale"
        'peer
        "britton-mac-pro"
        "br-tailnet"
        {
          enable_ssh = true,
          credentials_mode | force = 'artifact,
        }
    in
    let tailscale_sock =
      eval_service
        "tailscale"
        'peer
        "britton-mac-pro"
        "br-tailnet"
        {
          enable_ssh = true,
          credentials_mode | force = 'socket,
        }
    in
    let mesh_llm_nodes = {
      aspen1 = "seed",
      aspen2 = "joiner",
      aspen3 = "joiner",
      britton-desktop = "joiner",
      britton-mac-pro = "joiner",
    }
    in
    let mesh_llm_art =
      eval_service
        "mesh-llm"
        'default
        "britton-mac-pro"
        "mesh-llm-private-inference"
        {
          mode | force = "joiner",
          mesh_nodes | force = mesh_llm_nodes,
          mesh_bind_address | force = "100.106.23.67",
          backend_unit = "mac-pro-mlx-serve.service",
          credentials_mode | force = 'artifact,
        }
    in
    let mesh_llm_sock =
      eval_service
        "mesh-llm"
        'default
        "britton-mac-pro"
        "mesh-llm-private-inference"
        {
          mode | force = "joiner",
          mesh_nodes | force = mesh_llm_nodes,
          mesh_bind_address | force = "100.106.23.67",
          backend_unit = "mac-pro-mlx-serve.service",
          credentials_mode | force = 'socket,
        }
    in
    let borgbackup_art =
      eval_service
        "borgbackup"
        'client
        "aspen2"
        "borgbackup"
        {
          server = "aspen1",
          state.system.folders = ["/home", "/var"],
          credentials_mode | force = 'artifact,
        }
    in
    let borgbackup_sock =
      eval_service
        "borgbackup"
        'client
        "aspen2"
        "borgbackup"
        {
          server = "aspen1",
          state.system.folders = ["/home", "/var"],
          credentials_mode | force = 'socket,
        }
    in
    let grafana_art =
      eval_service
        "grafana"
        'server
        "aspen2"
        "grafana"
        {
          credentials_mode | force = 'artifact,
        }
    in
    let grafana_sock =
      eval_service
        "grafana"
        'server
        "aspen2"
        "grafana"
        {
          credentials_mode | force = 'socket,
        }
    in
    [
      # All 17 migrated services in 'socket mode: LoadCredential=<name>:/run/onix-creds/socket,
      # After/Wants=onix-creds-agent.socket, ZERO output.artifacts, and BOTH audits pass!
      check_socket_unit vaultwarden_sock "vaultwarden.service" "admin_token:/run/onix-creds/socket",
      check_socket_unit vaultwarden_sock "vaultwarden.service" "extra-env-0:/run/onix-creds/socket",
      check_socket_unit harmonia_sock "harmonia.service" "sign-key-0:/run/onix-creds/socket",
      check_socket_unit harmonia_custom_sock "harmonia.service" "sign-key-0:/run/custom-creds/agent.sock",
      check_socket_unit swarm_news_sock "swarm-news.service" "iroh-key:/run/onix-creds/socket",
      check_socket_unit swarm_news_sock "swarm-news.service" "bot-aspen1:/run/onix-creds/socket",
      check_socket_unit swarm_news_sock "swarm-news-dns.service" "api_token:/run/onix-creds/socket",
      check_socket_unit kiln_cluster_sock "kiln-fleet.service" "cluster-key:/run/onix-creds/socket",
      check_socket_unit kiln_agent_sock "kiln-fleet-status-reporter.service" "iroh-key:/run/onix-creds/socket",
      check_socket_unit cloudflare_sock "cloudflared-tunnel-aspen1-services.service" "credentials.json:/run/onix-creds/socket",
      check_socket_unit cloudflare_sock "cloudflare-tunnel-setup-aspen1-services.service" "api_token:/run/onix-creds/socket",
      check_socket_unit radicle_sock "radicle-node.service" "dev.radicle.node.secret:/run/onix-creds/socket",
      check_socket_unit radicle_sock "radicle-node.service" "dev.radicle.node.public:/run/onix-creds/socket",
      check_socket_unit renews_sock "renews-iroh.service" "bot-ada-grok:/run/onix-creds/socket",
      check_socket_unit renews_sock "renews-iroh.service" "iroh-key:/run/onix-creds/socket",
      check_socket_unit matrix_sock "matrix-synapse.service" "registration-shared-secret:/run/onix-creds/socket",
      check_socket_unit matrix_sock "matrix-synapse.service" "extra-config-0:/run/onix-creds/socket",
      check_socket_unit searxng_sock "searxng.service" "searx-env:/run/onix-creds/socket",
      check_socket_unit searxng_sock "searxng.service" "kagi-env:/run/onix-creds/socket",
      check_socket_unit searxng_sock "searxng.service" "tidal-env:/run/onix-creds/socket",
      !(std.record.has_field "EnvironmentFile" searxng_sock.host.units."searxng.service".sections.Service),
      check_socket_unit gdrive_sock "gdrive-vault-mount.service" "crypt-password:/run/onix-creds/socket",
      check_socket_unit gdrive_sock "gdrive-vault-s3.service" "s3-secret-key:/run/onix-creds/socket",
      check_socket_unit gdrive_sock "gdrive-backup-primary.service" "restic-password:/run/onix-creds/socket",
      check_socket_unit slurm_sock "munged.service" "munge.key:/run/onix-creds/socket",
      check_socket_unit mlx_sock "mac-pro-mlx-serve.service" "override-env:/run/onix-creds/socket",
      !(std.record.has_field "EnvironmentFile" mlx_sock.host.units."mac-pro-mlx-serve.service".sections.Service),
      check_socket_unit wpa_sock "supplicant-wld0.service" "wpa-supplicant-conf:/run/onix-creds/socket",
      # Wave 20 Track 4: users, tailscale, and mesh-llm pass in BOTH 'artifact and 'socket modes!
      std.record.has_field "user-password-brittonr" users_art.artifacts,
      credentials.assert_no_dangling_credentials users_art,
      check_socket_unit users_sock "user-password-brittonr.service" "user-password-hash:/run/onix-creds/socket",
      std.record.has_field "tailscale-br-tailnet" tailscale_art.artifacts,
      credentials.assert_no_dangling_credentials tailscale_art,
      check_socket_unit tailscale_sock "tailscaled-autoconnect.service" "tailscale-auth-key:/run/onix-creds/socket",
      std.record.has_field "mesh-llm-mesh-llm-private-inference-invites" mesh_llm_art.artifacts,
      credentials.assert_no_dangling_credentials mesh_llm_art,
      check_socket_unit mesh_llm_sock "mesh-llm-mesh-llm-private-inference.service" "invite-aspen1:/run/onix-creds/socket",
      check_socket_unit mesh_llm_sock "mesh-llm-mesh-llm-private-inference.service" "invite-aspen2:/run/onix-creds/socket",
      check_socket_unit mesh_llm_sock "mesh-llm-mesh-llm-private-inference.service" "invite-aspen3:/run/onix-creds/socket",
      check_socket_unit mesh_llm_sock "mesh-llm-mesh-llm-private-inference.service" "invite-britton-desktop:/run/onix-creds/socket",
      # Wave 27: borgbackup and grafana pass in BOTH 'artifact and 'socket modes!
      std.record.has_field "borgbackup" borgbackup_art.artifacts,
      credentials.assert_no_dangling_credentials borgbackup_art,
      check_socket_unit borgbackup_sock "borgbackup-job-aspen1.service" "borgbackup.repokey:/run/onix-creds/socket",
      check_socket_unit borgbackup_sock "borgbackup-job-aspen1.service" "borgbackup.ssh:/run/onix-creds/socket",
      std.record.has_field "grafana" grafana_art.artifacts,
      credentials.assert_no_dangling_credentials grafana_art,
      check_socket_unit grafana_sock "grafana.service" "admin_password:/run/onix-creds/socket",
      check_socket_unit grafana_sock "grafana.service" "secret_key:/run/onix-creds/socket",
    ]
    |> std.test.assert_all
  in
  let eval_inventory_instance = fun target_machine inv inst_name r_name =>
    let inst_def = std.record.get inst_name inv.instances in
    let mod = std.record.get inst_def.service service_catalog in
    let mock_pkgs = mock_pkgs_for mod in
    let placement = std.record.get r_name inst_def.roles in
    let role_defaults = std.record.get r_name mod.interface.roles in
    let role_settings =
      if std.record.has_field "settings" placement then
        placement.settings
      else
        {}
    in
    let machine_settings =
      if std.record.has_field "machines" placement
      && std.is_record placement.machines
      && std.record.has_field target_machine placement.machines
      && std.record.has_field "settings" (std.record.get target_machine placement.machines) then
        (std.record.get target_machine placement.machines).settings
      else
        {}
    in
    let raw_args =
      (
        onix.testing.mock_args {
          service = inst_def.service,
          role_name = role_tag r_name,
          instance_name = inst_name,
          machine_name = target_machine,
          settings = role_defaults & role_settings & machine_settings,
          packages = mock_pkgs,
        }
      )
      & {
        inventory | force = inv,
        instance | force = inst_def,
      }
    in
    (mod.impl raw_args).output
  in
  let inventory = ((import "inventory.ncl") onix) | onix.Inventory in
  # aspen2 as an OnixOS systemd host (onixos/host/inventory.ncl).
  let host_inventory = ((import "host/inventory.ncl") onix) | onix.Inventory in
  # aspen1 full production-parity OnixOS systemd host (onixos/host/aspen1-inventory.ncl).
  let aspen1_host_inventory = ((import "host/aspen1-inventory.ncl") onix) | onix.Inventory in
  # aspen3 zero-Nix ZFS-root desktop/workstation OnixOS systemd host (onixos/host/aspen3-inventory.ncl).
  let aspen3_host_inventory = ((import "host/aspen3-inventory.ncl") onix) | onix.Inventory in
  # britton-mac-pro Apple Silicon M2 Ultra OnixOS systemd host (onixos/host/britton-mac-pro-inventory.ncl).
  let britton_mac_pro_host_inventory = ((import "host/britton-mac-pro-inventory.ncl") onix) | onix.Inventory in
  # britton-desktop zero-Nix ext4-root + ZFS-/nix control-plane OnixOS systemd host (onixos/host/britton-desktop-inventory.ncl).
  let britton_desktop_host_inventory = ((import "host/britton-desktop-inventory.ncl") onix) | onix.Inventory in
  let aspen1_audit = audit_host_inventory "aspen1" aspen1_host_inventory in
  let aspen2_audit = audit_host_inventory "aspen2" host_inventory in
  let aspen3_audit = audit_host_inventory "aspen3" aspen3_host_inventory in
  let britton_desktop_audit = audit_host_inventory "britton-desktop" britton_desktop_host_inventory in
  let britton_mac_pro_audit_raw = audit_host_inventory "britton-mac-pro" britton_mac_pro_host_inventory in
  let britton_mac_pro_audit =
    britton_mac_pro_audit_raw
    & {
      zero_clan_vars_passed =
        [
          britton_mac_pro_audit_raw.audited_artifacts == 0,
          britton_mac_pro_audit_raw.audited_artifact_files == 0,
          credentials.assert_zero_clan_vars britton_mac_pro_audit_raw.merged_output,
        ]
        |> std.test.assert_all,
    }
  in
  let aspen1_host_instance_names = std.record.fields aspen1_host_inventory.instances in
  let aspen2_host_instance_names = std.record.fields host_inventory.instances in
  let aspen3_host_instance_names = std.record.fields aspen3_host_inventory.instances in
  let britton_desktop_host_instance_names = std.record.fields britton_desktop_host_inventory.instances in
  let britton_mac_pro_host_instance_names = std.record.fields britton_mac_pro_host_inventory.instances in
  let host_vault_wiring_tests =
    let aspen1_vault = eval_inventory_instance "aspen1" aspen1_host_inventory "aspen-vault" "host" in
    let aspen1_creds = eval_inventory_instance "aspen1" aspen1_host_inventory "onix-creds-agent" "host" in
    let aspen1_cloudflare = eval_inventory_instance "aspen1" aspen1_host_inventory "cloudflare-tunnel" "host" in
    let aspen1_gdrive = eval_inventory_instance "aspen1" aspen1_host_inventory "gdrive-vault" "host" in
    let aspen1_harmonia = eval_inventory_instance "aspen1" aspen1_host_inventory "harmonia" "host" in
    let aspen1_kiln_cluster = eval_inventory_instance "aspen1" aspen1_host_inventory "kiln-fleet-cluster" "host" in
    let aspen1_matrix = eval_inventory_instance "aspen1" aspen1_host_inventory "matrix-synapse" "host" in
    let aspen1_radicle = eval_inventory_instance "aspen1" aspen1_host_inventory "radicle-node" "host" in
    let aspen1_renews = eval_inventory_instance "aspen1" aspen1_host_inventory "renews-iroh" "host" in
    let aspen1_searxng = eval_inventory_instance "aspen1" aspen1_host_inventory "searxng" "host" in
    let aspen1_slurm = eval_inventory_instance "aspen1" aspen1_host_inventory "slurm" "worker" in
    let aspen1_swarm_news = eval_inventory_instance "aspen1" aspen1_host_inventory "swarm-news" "host" in
    let aspen1_tailscale = eval_inventory_instance "aspen1" aspen1_host_inventory "br-tailnet" "peer" in
    let aspen1_users = eval_inventory_instance "aspen1" aspen1_host_inventory "user-brittonr" "default" in
    let aspen1_vaultwarden = eval_inventory_instance "aspen1" aspen1_host_inventory "vaultwarden" "host" in
    let aspen2_vault = eval_inventory_instance "aspen2" host_inventory "aspen-vault" "host" in
    let aspen2_creds = eval_inventory_instance "aspen2" host_inventory "onix-creds-agent" "host" in
    let aspen2_kiln_agent = eval_inventory_instance "aspen2" host_inventory "kiln-fleet-agent" "host" in
    let aspen2_tailscale = eval_inventory_instance "aspen2" host_inventory "br-tailnet" "peer" in
    let aspen2_users = eval_inventory_instance "aspen2" host_inventory "user-brittonr" "default" in
    let aspen2_mesh_llm = eval_inventory_instance "aspen2" host_inventory "mesh-llm-private-inference" "default" in
    let aspen2_borgbackup = eval_inventory_instance "aspen2" host_inventory "borgbackup" "client" in
    let aspen2_grafana = eval_inventory_instance "aspen2" host_inventory "grafana" "server" in
    let aspen3_vault = eval_inventory_instance "aspen3" aspen3_host_inventory "aspen-vault" "host" in
    let aspen3_creds = eval_inventory_instance "aspen3" aspen3_host_inventory "onix-creds-agent" "host" in
    let desktop_vault = eval_inventory_instance "britton-desktop" britton_desktop_host_inventory "aspen-vault" "host" in
    let desktop_creds = eval_inventory_instance "britton-desktop" britton_desktop_host_inventory "onix-creds-agent" "host" in
    let mac_pro_vault = eval_inventory_instance "britton-mac-pro" britton_mac_pro_host_inventory "aspen-vault" "host" in
    let mac_pro_creds = eval_inventory_instance "britton-mac-pro" britton_mac_pro_host_inventory "onix-creds-agent" "host" in
    let mac_pro_iroh = eval_inventory_instance "britton-mac-pro" britton_mac_pro_host_inventory "iroh-fleet" "host" in
    let aspen1_creds_cfg = std.deserialize 'Json aspen1_creds.host.files."onix-creds-agent/config.json".text in
    let aspen2_creds_cfg = std.deserialize 'Json aspen2_creds.host.files."onix-creds-agent/config.json".text in
    let aspen3_creds_cfg = std.deserialize 'Json aspen3_creds.host.files."onix-creds-agent/config.json".text in
    let desktop_creds_cfg = std.deserialize 'Json desktop_creds.host.files."onix-creds-agent/config.json".text in
    let mac_pro_creds_cfg = std.deserialize 'Json mac_pro_creds.host.files."onix-creds-agent/config.json".text in
    let mac_pro_iroh_cfg = std.deserialize 'Json mac_pro_iroh.host.files."kiln/iroh-fleet.json".text in
    let aspen1_vault_svc = aspen1_vault.host.units."aspen-vault.service".sections.Service in
    let aspen2_vault_svc = aspen2_vault.host.units."aspen-vault.service".sections.Service in
    let expected_aspen_vault_store = "/nix/store/ymw27zs6xxfg9k7wwwx2rjjz5ll2vp6f-aspen-vault-0.1.0-ad3d7e728" in
    let expected_aspen_vault_bin = "%{expected_aspen_vault_store}/bin/aspen-vault" in
    let ep_desktop = "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@192.168.1.252:8444" in
    let ep_aspen1 = "iroh://1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94@192.168.1.239:8444" in
    let ep_aspen3 = "iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@192.168.1.132:8444" in
    let ep_aspen2 = "iroh://7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa@192.168.1.130:8444" in
    let ep_mac_pro = "iroh://9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846@192.168.1.52:8444" in
    let expected_aspen1_vault_endpoints = ["http://192.168.1.239:8443", ep_desktop, ep_aspen3, ep_aspen2, ep_mac_pro] in
    let expected_aspen2_vault_endpoints = ["http://192.168.1.239:8443", "http://127.0.0.1:8443", ep_desktop, ep_aspen1, ep_aspen3, ep_mac_pro] in
    let expected_aspen3_vault_endpoints = ["http://192.168.1.239:8443", "http://127.0.0.1:8443", ep_desktop, ep_aspen1, ep_aspen2, ep_mac_pro] in
    let expected_desktop_vault_endpoints = ["http://192.168.1.239:8443", "http://127.0.0.1:8443", ep_aspen1, ep_aspen3, ep_aspen2, ep_mac_pro] in
    let expected_mac_pro_vault_endpoints = ["http://192.168.1.239:8443", "http://127.0.0.1:8443", ep_desktop, ep_aspen1, ep_aspen3, ep_aspen2] in
    let fleet_vault_outputs = {
      "britton-desktop" = desktop_vault,
      "aspen1" = aspen1_vault,
      "aspen3" = aspen3_vault,
      "aspen2" = aspen2_vault,
      "britton-mac-pro" = mac_pro_vault,
    }
    in
    let iroh_fleet_peers_by_host =
      mac_pro_iroh_cfg.peers
      |> std.array.map (fun p => { field = p.host, value = p })
      |> std.record.from_array
    in
    let check_replicated_vault = fun host_name vault_out =>
      let raw = vault_out.host.files."aspen-vault/replication-policy.json".text in
      let pol = std.deserialize 'Json raw in
      let peer_map = std.deserialize 'Json vault_out.host.files."aspen-vault/peer-map.json".text in
      let svc = vault_out.host.units."aspen-vault.service".sections.Service in
      let fleet_peer = std.record.get host_name iroh_fleet_peers_by_host in
      let expected_listen = "%{fleet_peer.lan_ipv4}:8444" in
      let expected_peer_count = if host_name == "aspen3" then 6 else 5 in
      let extra_peers_ok =
        if host_name == "aspen3" then
          std.record.has_field "ebc50af23c83565e7bd1ef28ebf7bcd8804de8f1c0fee26370a2cb4fd82535a7" peer_map.peers
          && std.record.get "ebc50af23c83565e7bd1ef28ebf7bcd8804de8f1c0fee26370a2cb4fd82535a7" peer_map.peers == "brittonr-aspen3"
        else
          true
      in
      pol.schema == "aspen.vault-replication-policy.v1"
      && pol.enabled == true
      && pol.machine == host_name
      && pol.self_endpoint_id == fleet_peer.kiln_endpoint_id
      && pol.iroh_key_file == "/var/lib/kiln-fleet/iroh-secret.key"
      && pol.iroh_listen == expected_listen
      && pol.peer_map_file == "/etc/aspen-vault/peer-map.json"
      && pol.cluster_size == 5
      && pol.kek_peer_quorum == 3
      && std.array.length pol.peers == 4
      && !(std.array.any (fun p => p.host == host_name) pol.peers)
      && !(std.string.contains "100." raw)
      && std.array.elem "iroh-key:/var/lib/kiln-fleet/iroh-secret.key" svc.LoadCredential
      && std.string.contains "--iroh-key-file %d/iroh-key --peer-map /etc/aspen-vault/peer-map.json --iroh-listen %{expected_listen}" svc.ExecStart
      && std.array.length (std.record.fields peer_map.peers) == expected_peer_count
      && extra_peers_ok
      && std.record.get fleet_peer.kiln_endpoint_id peer_map.peers == host_name
    in
    let check_creds_iroh_alignment = fun host_name creds_out =>
      let creds_cfg = std.deserialize 'Json creds_out.host.files."onix-creds-agent/config.json".text in
      let creds_svc = creds_out.host.units."onix-creds-agent.service".sections.Service in
      let self_vault_pol =
        std.deserialize 'Json (std.record.get host_name fleet_vault_outputs).host.files."aspen-vault/replication-policy.json".text
      in
      let self_eid = (std.record.get host_name iroh_fleet_peers_by_host).kiln_endpoint_id in
      let client_key_matches_self_vault =
        creds_cfg.iroh_key_file == self_vault_pol.iroh_key_file
        && creds_cfg.iroh_key_file == "/var/lib/kiln-fleet/iroh-secret.key"
        && creds_cfg.iroh_key_credential == "%d/iroh-key"
        && std.array.elem "iroh-key:/var/lib/kiln-fleet/iroh-secret.key" creds_svc.LoadCredential
        && creds_svc.Environment == ["ONIX_CREDS_IROH_KEY_FILE=%d/iroh-key"]
      in
      let client_eid_authorized_on_all_servers =
        fleet_vault_outputs
        |> std.record.values
        |> std.array.all (fun srv =>
          let pm = std.deserialize 'Json srv.host.files."aspen-vault/peer-map.json".text in
          std.record.has_field self_eid pm.peers && std.record.get self_eid pm.peers == host_name
        )
      in
      let iroh_eps = creds_cfg.vault_endpoints |> std.array.filter (fun ep => std.string.is_match "^iroh://" ep) in
      let expected_http_prefix_ok =
        if host_name == "aspen1" then
          std.array.at 0 creds_cfg.vault_endpoints == "http://192.168.1.239:8443"
          && std.array.length creds_cfg.vault_endpoints == 5
        else
          std.array.at 0 creds_cfg.vault_endpoints == "http://192.168.1.239:8443"
          && std.array.at 1 creds_cfg.vault_endpoints == "http://127.0.0.1:8443"
          && std.array.length creds_cfg.vault_endpoints == 6
      in
      client_key_matches_self_vault
      && client_eid_authorized_on_all_servers
      && expected_http_prefix_ok
      && !(creds_cfg.vault_endpoints |> std.array.any (fun ep => std.string.contains "100." ep))
      && std.array.length iroh_eps == 4
      && (
        iroh_eps
        |> std.array.all (fun ep =>
          let rest = std.string.substring 7 (std.string.length ep) ep in
          let parts = std.string.split "@" rest in
          let eid = std.array.at 0 parts in
          let addr = std.array.at 1 parts in
          let matched_targets =
            fleet_vault_outputs
            |> std.record.to_array
            |> std.array.filter (fun entry =>
              let target_pol = std.deserialize 'Json entry.value.host.files."aspen-vault/replication-policy.json".text in
              let target_svc = entry.value.host.units."aspen-vault.service".sections.Service in
              let target_fleet = std.record.get entry.field iroh_fleet_peers_by_host in
              target_pol.self_endpoint_id == eid
              && target_fleet.kiln_endpoint_id == eid
              && target_pol.iroh_listen == addr
              && std.array.elem "iroh-key:/var/lib/kiln-fleet/iroh-secret.key" target_svc.LoadCredential
            )
          in
          std.array.length matched_targets == 1
        )
      )
    in
    let expected_aspen1_mappings = [
      {
        unit = "cloudflared-tunnel-aspen1-services.service",
        credential_name = "credentials.json",
        scope = "machine:aspen1",
        artifact = "cloudflare-tunnel-aspen1-services",
        file = "credentials.json",
      },
      {
        unit = "gdrive-backup-personal.service",
        credential_name = "rclone-conf",
        scope = "shared",
        artifact = "gdrive-backup-personal",
        file = "rclone-conf",
      },
      {
        unit = "gdrive-backup-personal.service",
        credential_name = "restic-password",
        scope = "shared",
        artifact = "gdrive-backup-personal",
        file = "restic-password",
      },
      {
        unit = "gdrive-backup-primary.service",
        credential_name = "rclone-conf",
        scope = "shared",
        artifact = "gdrive-backup-primary",
        file = "rclone-conf",
      },
      {
        unit = "gdrive-backup-primary.service",
        credential_name = "restic-password",
        scope = "shared",
        artifact = "gdrive-backup-primary",
        file = "restic-password",
      },
      {
        unit = "gdrive-vault-mount.service",
        credential_name = "crypt-password",
        scope = "shared",
        artifact = "gdrive-vault",
        file = "crypt-password",
      },
      {
        unit = "gdrive-vault-mount.service",
        credential_name = "crypt-salt",
        scope = "shared",
        artifact = "gdrive-vault",
        file = "crypt-salt",
      },
      {
        unit = "gdrive-vault-mount.service",
        credential_name = "personal-rclone-conf",
        scope = "shared",
        artifact = "gdrive-backup-personal",
        file = "rclone-conf",
      },
      {
        unit = "gdrive-vault-mount.service",
        credential_name = "primary-rclone-conf",
        scope = "shared",
        artifact = "gdrive-backup-primary",
        file = "rclone-conf",
      },
      {
        unit = "gdrive-vault-s3.service",
        credential_name = "crypt-password",
        scope = "shared",
        artifact = "gdrive-vault",
        file = "crypt-password",
      },
      {
        unit = "gdrive-vault-s3.service",
        credential_name = "crypt-salt",
        scope = "shared",
        artifact = "gdrive-vault",
        file = "crypt-salt",
      },
      {
        unit = "gdrive-vault-s3.service",
        credential_name = "personal-rclone-conf",
        scope = "shared",
        artifact = "gdrive-backup-personal",
        file = "rclone-conf",
      },
      {
        unit = "gdrive-vault-s3.service",
        credential_name = "primary-rclone-conf",
        scope = "shared",
        artifact = "gdrive-backup-primary",
        file = "rclone-conf",
      },
      {
        unit = "gdrive-vault-s3.service",
        credential_name = "s3-secret-key",
        scope = "shared",
        artifact = "gdrive-vault",
        file = "s3-secret-key",
      },
      {
        unit = "harmonia.service",
        credential_name = "sign-key-0",
        scope = "machine:aspen1",
        artifact = "nix-signing-key",
        file = "key",
      },
      {
        unit = "kiln-fleet.service",
        credential_name = "cluster-key",
        scope = "shared",
        artifact = "kiln-fleet-cluster-key",
        file = "cluster.key",
      },
      {
        unit = "matrix-synapse.service",
        credential_name = "registration-shared-secret",
        scope = "machine:aspen1",
        artifact = "matrix-synapse",
        file = "synapse-registration_shared_secret",
      },
      {
        unit = "munged.service",
        credential_name = "munge.key",
        scope = "shared",
        artifact = "slurm-munge-key",
        file = "munge.key",
      },
      {
        unit = "radicle-node.service",
        credential_name = "dev.radicle.node.public",
        scope = "machine:aspen1",
        artifact = "radicle-node-radicle-forge-bootstrap",
        file = "node-public-key",
      },
      {
        unit = "radicle-node.service",
        credential_name = "dev.radicle.node.secret",
        scope = "machine:aspen1",
        artifact = "radicle-node-radicle-forge-bootstrap",
        file = "node-private-key",
      },
      {
        unit = "renews-iroh.service",
        credential_name = "bot-ada-grok",
        scope = "machine:aspen1",
        artifact = "renews-bot-passwords",
        file = "ada-grok",
      },
      {
        unit = "renews-iroh.service",
        credential_name = "bot-britton-grok",
        scope = "machine:aspen1",
        artifact = "renews-bot-passwords",
        file = "britton-grok",
      },
      {
        unit = "searxng.service",
        credential_name = "kagi-env",
        scope = "machine:aspen1",
        artifact = "searxng-searxng-aspen1-kagi",
        file = "env-file",
      },
      {
        unit = "searxng.service",
        credential_name = "searx-env",
        scope = "machine:aspen1",
        artifact = "searxng-searxng-aspen1",
        file = "env-file",
      },
      {
        unit = "searxng.service",
        credential_name = "tidal-env",
        scope = "machine:aspen1",
        artifact = "searxng-searxng-aspen1-tidal",
        file = "env-file",
      },
      {
        unit = "swarm-news-dns.service",
        credential_name = "api_token",
        scope = "shared",
        artifact = "cloudflare-cloudflare-brittonr",
        file = "api_token",
      },
      {
        unit = "swarm-news.service",
        credential_name = "bot-aspen1",
        scope = "shared",
        artifact = "swarm-news-password-aspen1",
        file = "password",
      },
      {
        unit = "swarm-news.service",
        credential_name = "bot-aspen3",
        scope = "shared",
        artifact = "swarm-news-password-aspen3",
        file = "password",
      },
      {
        unit = "swarm-news.service",
        credential_name = "bot-britton-desktop",
        scope = "shared",
        artifact = "swarm-news-password-britton-desktop",
        file = "password",
      },
      {
        unit = "swarm-news.service",
        credential_name = "bot-kiln",
        scope = "shared",
        artifact = "swarm-news-password-kiln",
        file = "password",
      },
      {
        unit = "swarm-news.service",
        credential_name = "iroh-key",
        scope = "machine:aspen1",
        artifact = "swarm-news-server",
        file = "secret-key",
      },
      {
        unit = "tailscaled-autoconnect.service",
        credential_name = "tailscale-auth-key",
        scope = "shared",
        artifact = "tailscale-br-tailnet",
        file = "auth_key",
      },
      {
        unit = "user-password-brittonr.service",
        credential_name = "user-password-hash",
        scope = "machine:aspen1",
        artifact = "user-password-brittonr",
        file = "user-password-hash",
      },
      {
        unit = "vaultwarden.service",
        credential_name = "admin_token",
        scope = "machine:aspen1",
        artifact = "vaultwarden-brittonr-vault",
        file = "admin_token",
      },
    ]
    in
    let collect_socket_cred_keys = fun units_map =>
      units_map
      |> std.record.fields
      |> std.array.sort std.string.compare
      |> std.array.flat_map (fun u_name =>
        let u = std.record.get u_name units_map in
        if std.record.has_field "sections" u
        && std.record.has_field "Service" u.sections
        && std.record.has_field "LoadCredential" u.sections.Service then
          let raw_lc = u.sections.Service.LoadCredential in
          let lc_list = if std.is_array raw_lc then raw_lc else [raw_lc] in
          lc_list
          |> std.array.filter (fun item => std.string.is_match ":/run/onix-creds/socket$" item)
          |> std.array.map (fun item =>
            let cred_name = std.array.first (std.string.split ":" item) in
            "%{u_name}/%{cred_name}"
          )
        else
          []
      )
      |> std.array.sort std.string.compare
    in
    let aspen1_unit_socket_keys = collect_socket_cred_keys aspen1_audit.merged_output.units in
    let aspen1_mapping_keys =
      aspen1_creds_cfg.mappings
      |> std.array.map (fun m => "%{m.unit}/%{m.credential_name}")
      |> std.array.sort std.string.compare
    in
    let aspen2_unit_socket_keys = collect_socket_cred_keys aspen2_audit.merged_output.units in
    let aspen2_mapping_keys =
      aspen2_creds_cfg.mappings
      |> std.array.map (fun m => "%{m.unit}/%{m.credential_name}")
      |> std.array.sort std.string.compare
    in
    let aspen2_watchdog_policy_preview = {
      schema_version = 1,
      machine = "aspen2",
      grace_secs = 90,
      interval_secs = 15,
      watchdog_bin = "/run/current-system/sw/bin/systemctl",
      rollback_policy = { mode = "dry_run" },
      checks = [
        { name = "network", unit = "systemd-networkd.service", required = true, timeout_secs = 30, order = 10 },
        { name = "sshd", unit = "sshd.service", required = true, timeout_secs = 30, order = 20 },
        { name = "creds_agent", unit = "onix-creds-agent.socket", required = true, timeout_secs = 30, order = 30 },
        { name = "aspen_vault", unit = "aspen-vault.service", required = true, timeout_secs = 30, order = 40 },
      ],
    }
    in
    let allowed_non_service_artifacts = [
      "berkeley-mono-font",
      "initrd-ssh",
      "openssh",
      "openssh-ca",
    ]
    in
    let canary_required_watchdog_units = [
      "systemd-networkd.service",
      "sshd.service",
      "onix-creds-agent.socket",
      "aspen-vault.service",
    ]
    in
    let canary_host_managed_watchdog_units = [
      "sshd.service",
      "onix-creds-agent.socket",
      "aspen-vault.service",
    ]
    in
    let expected_aspen2_mappings = [
      {
        unit = "borgbackup-job-aspen1.service",
        credential_name = "borgbackup.repokey",
        scope = "machine:aspen2",
        artifact = "borgbackup",
        file = "borgbackup.repokey",
      },
      {
        unit = "borgbackup-job-aspen1.service",
        credential_name = "borgbackup.ssh",
        scope = "machine:aspen2",
        artifact = "borgbackup",
        file = "borgbackup.ssh",
      },
      {
        unit = "grafana.service",
        credential_name = "admin_password",
        scope = "machine:aspen2",
        artifact = "grafana",
        file = "admin_password",
      },
      {
        unit = "grafana.service",
        credential_name = "secret_key",
        scope = "machine:aspen2",
        artifact = "grafana",
        file = "secret_key",
      },
      {
        unit = "kiln-fleet-status-reporter.service",
        credential_name = "iroh-key",
        scope = "machine:aspen2",
        artifact = "kiln-fleet",
        file = "iroh-secret.key",
      },
      {
        unit = "mesh-llm-mesh-llm-private-inference.service",
        credential_name = "invite-aspen1",
        scope = "shared",
        artifact = "mesh-llm-mesh-llm-private-inference-invites",
        file = "aspen1",
      },
      {
        unit = "mesh-llm-mesh-llm-private-inference.service",
        credential_name = "invite-aspen3",
        scope = "shared",
        artifact = "mesh-llm-mesh-llm-private-inference-invites",
        file = "aspen3",
      },
      {
        unit = "mesh-llm-mesh-llm-private-inference.service",
        credential_name = "invite-britton-desktop",
        scope = "shared",
        artifact = "mesh-llm-mesh-llm-private-inference-invites",
        file = "britton-desktop",
      },
      {
        unit = "tailscaled-autoconnect.service",
        credential_name = "tailscale-auth-key",
        scope = "shared",
        artifact = "tailscale-br-tailnet",
        file = "auth_key",
      },
      {
        unit = "user-password-brittonr.service",
        credential_name = "user-password-hash",
        scope = "machine:aspen2",
        artifact = "user-password-brittonr",
        file = "user-password-hash",
      },
    ]
    in
    [
      # Both aspen1 and aspen2 inventories include aspen-vault and onix-creds-agent
      std.array.elem "aspen-vault" aspen1_host_instance_names,
      std.array.elem "onix-creds-agent" aspen1_host_instance_names,
      std.array.elem "aspen-vault" aspen2_host_instance_names,
      std.array.elem "onix-creds-agent" aspen2_host_instance_names,
      std.array.elem "onix-creds-agent" britton_mac_pro_host_instance_names,

      # aspen1 5-node replicated Aspen Vault (direct-LAN RFC1918 HTTP firewalled strictly to the 5 fleet /32 hosts on enp191s0, live Iroh :8444, zero Tailscale SPOF, zero Clan vars)
      std.is_string (std.serialize 'Json aspen1_host_inventory.instances),
      aspen1_vault_svc.ExecStart
      == "%{expected_aspen_vault_bin} serve --listen 192.168.1.239:8443 --kek-file %d/kek --state-dir /var/lib/aspen-vault --iroh-key-file %d/iroh-key --peer-map /etc/aspen-vault/peer-map.json --iroh-listen 192.168.1.239:8444",
      aspen1_vault.host.firewall.allowed_tcp_ports == [],
      aspen1_vault.host.firewall.interfaces.enp191s0.allowed_tcp_ports == [],
      aspen1_vault.host.firewall.extra_input_rules
      == ["iifname \"enp191s0\" ip saddr { 192.168.1.130, 192.168.1.132, 192.168.1.239, 192.168.1.252, 192.168.1.52 } tcp dport 8443 counter accept comment \"aspen-vault direct-LAN HTTP\""],
      !(std.string.contains "/24" (std.array.first aspen1_vault.host.firewall.extra_input_rules)),
      !(std.array.elem "tailscaled.service" aspen1_vault.host.units."aspen-vault.service".sections.Unit.After),
      aspen1_vault.host.packages == [expected_aspen_vault_store],
      aspen1_vault_svc.LoadCredential
      == ["kek:/var/lib/aspen-vault/kek.key", "iroh-key:/var/lib/kiln-fleet/iroh-secret.key"],
      !(std.record.has_field "artifacts" aspen1_vault),
      credentials.assert_no_dangling_credentials aspen1_vault,
      credentials.assert_zero_clan_vars aspen1_vault,
      check_replicated_vault "aspen1" aspen1_vault,
      check_creds_iroh_alignment "aspen1" aspen1_creds,

      # aspen1 onix-creds-agent (local loopback primary + 4 direct-LAN Iroh /onix/vault/1 peers, zero Tailscale SPOF, zero Clan vars)
      aspen1_creds_cfg.machine_name == "aspen1",
      aspen1_creds_cfg.vault_endpoints == expected_aspen1_vault_endpoints,
      aspen1_creds_cfg.mappings == expected_aspen1_mappings,
      aspen1_creds.host.units."onix-creds-agent.service".sections.Service.LoadCredential
      == ["sealing-key:/var/lib/onix-creds-agent/sealing.key", "iroh-key:/var/lib/kiln-fleet/iroh-secret.key"],
      !(std.record.has_field "artifacts" aspen1_creds),
      credentials.assert_no_dangling_credentials aspen1_creds,
      credentials.assert_zero_clan_vars aspen1_creds,

      # Wave 28 + Wave 29: ALL 13 socket-capable services on aspen1 migrated to 'socket mode
      # with zero service Clan vars/ artifacts and 1-to-1 (unit, credential_name) mapping parity
      check_socket_unit aspen1_cloudflare "cloudflared-tunnel-aspen1-services.service" "credentials.json:/run/onix-creds/socket",
      check_socket_unit aspen1_gdrive "gdrive-vault-mount.service" "primary-rclone-conf:/run/onix-creds/socket",
      check_socket_unit aspen1_gdrive "gdrive-vault-mount.service" "personal-rclone-conf:/run/onix-creds/socket",
      check_socket_unit aspen1_gdrive "gdrive-vault-mount.service" "crypt-password:/run/onix-creds/socket",
      check_socket_unit aspen1_gdrive "gdrive-vault-mount.service" "crypt-salt:/run/onix-creds/socket",
      check_socket_unit aspen1_gdrive "gdrive-vault-s3.service" "primary-rclone-conf:/run/onix-creds/socket",
      check_socket_unit aspen1_gdrive "gdrive-vault-s3.service" "personal-rclone-conf:/run/onix-creds/socket",
      check_socket_unit aspen1_gdrive "gdrive-vault-s3.service" "crypt-password:/run/onix-creds/socket",
      check_socket_unit aspen1_gdrive "gdrive-vault-s3.service" "crypt-salt:/run/onix-creds/socket",
      check_socket_unit aspen1_gdrive "gdrive-vault-s3.service" "s3-secret-key:/run/onix-creds/socket",
      check_socket_unit aspen1_gdrive "gdrive-backup-primary.service" "rclone-conf:/run/onix-creds/socket",
      check_socket_unit aspen1_gdrive "gdrive-backup-primary.service" "restic-password:/run/onix-creds/socket",
      check_socket_unit aspen1_gdrive "gdrive-backup-personal.service" "rclone-conf:/run/onix-creds/socket",
      check_socket_unit aspen1_gdrive "gdrive-backup-personal.service" "restic-password:/run/onix-creds/socket",
      check_socket_unit aspen1_harmonia "harmonia.service" "sign-key-0:/run/onix-creds/socket",
      check_socket_unit aspen1_kiln_cluster "kiln-fleet.service" "cluster-key:/run/onix-creds/socket",
      check_socket_unit aspen1_matrix "matrix-synapse.service" "registration-shared-secret:/run/onix-creds/socket",
      check_socket_unit aspen1_radicle "radicle-node.service" "dev.radicle.node.secret:/run/onix-creds/socket",
      check_socket_unit aspen1_radicle "radicle-node.service" "dev.radicle.node.public:/run/onix-creds/socket",
      check_socket_unit aspen1_renews "renews-iroh.service" "bot-ada-grok:/run/onix-creds/socket",
      check_socket_unit aspen1_renews "renews-iroh.service" "bot-britton-grok:/run/onix-creds/socket",
      check_socket_unit aspen1_searxng "searxng.service" "searx-env:/run/onix-creds/socket",
      check_socket_unit aspen1_searxng "searxng.service" "kagi-env:/run/onix-creds/socket",
      check_socket_unit aspen1_searxng "searxng.service" "tidal-env:/run/onix-creds/socket",
      check_socket_unit aspen1_slurm "munged.service" "munge.key:/run/onix-creds/socket",
      check_socket_unit aspen1_swarm_news "swarm-news.service" "iroh-key:/run/onix-creds/socket",
      check_socket_unit aspen1_swarm_news "swarm-news.service" "bot-aspen1:/run/onix-creds/socket",
      check_socket_unit aspen1_swarm_news "swarm-news.service" "bot-aspen3:/run/onix-creds/socket",
      check_socket_unit aspen1_swarm_news "swarm-news.service" "bot-britton-desktop:/run/onix-creds/socket",
      check_socket_unit aspen1_swarm_news "swarm-news.service" "bot-kiln:/run/onix-creds/socket",
      check_socket_unit aspen1_swarm_news "swarm-news-dns.service" "api_token:/run/onix-creds/socket",
      check_socket_unit aspen1_tailscale "tailscaled-autoconnect.service" "tailscale-auth-key:/run/onix-creds/socket",
      check_socket_unit aspen1_users "user-password-brittonr.service" "user-password-hash:/run/onix-creds/socket",
      check_socket_unit aspen1_vaultwarden "vaultwarden.service" "admin_token:/run/onix-creds/socket",
      aspen1_unit_socket_keys == aspen1_mapping_keys,
      std.array.length aspen1_mapping_keys == 34,
      aspen2_unit_socket_keys == aspen2_mapping_keys,
      std.array.length aspen2_mapping_keys == 10,
      !(std.record.has_field "cloudflare-cloudflare-brittonr" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "gdrive-backup-personal" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "gdrive-backup-primary" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "gdrive-vault" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "kiln-fleet-cluster-key" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "matrix-synapse" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "nix-signing-key" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "radicle-node-radicle-forge-bootstrap" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "renews-bot-passwords" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "searxng-searxng-aspen1" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "searxng-searxng-aspen1-kagi" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "searxng-searxng-aspen1-tidal" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "slurm-munge-key" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "swarm-news-password-aspen1" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "swarm-news-password-aspen3" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "swarm-news-password-britton-desktop" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "swarm-news-password-kiln" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "swarm-news-server" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "tailscale-br-tailnet" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "user-password-brittonr" aspen1_audit.merged_output.artifacts),
      !(std.record.has_field "vaultwarden-brittonr-vault" aspen1_audit.merged_output.artifacts),

      # aspen2 5-node replicated Aspen Vault (standalone minimal-TCB /mantle/store aspen-vault binary, loopback HTTP + live Iroh :8444, zero Clan vars)
      std.is_string (std.serialize 'Json host_inventory.instances),
      aspen2_vault_svc.ExecStart
      == "/mantle/store/ymw27zs6xxfg9k7wwwx2rjjz5ll2vp6f-aspen-vault-0.1.0-ad3d7e728/bin/aspen-vault serve --listen 127.0.0.1:8443 --kek-file %d/kek --state-dir /var/lib/aspen-vault --iroh-key-file %d/iroh-key --peer-map /etc/aspen-vault/peer-map.json --iroh-listen 192.168.1.130:8444",
      aspen2_vault.host.packages == ["/mantle/store/ymw27zs6xxfg9k7wwwx2rjjz5ll2vp6f-aspen-vault-0.1.0-ad3d7e728"],
      aspen2_vault_svc.LoadCredential
      == ["kek:/var/lib/aspen-vault/kek.key", "iroh-key:/var/lib/kiln-fleet/iroh-secret.key"],
      !(std.record.has_field "artifacts" aspen2_vault),
      credentials.assert_no_dangling_credentials aspen2_vault,
      credentials.assert_zero_clan_vars aspen2_vault,

      # aspen2 onix-creds-agent (local loopback primary + 4 direct-LAN Iroh /onix/vault/1 peers, keyed mappings_map, zero Clan vars)
      aspen2_creds_cfg.machine_name == "aspen2",
      aspen2_creds_cfg.vault_endpoints == expected_aspen2_vault_endpoints,
      check_replicated_vault "aspen2" aspen2_vault,
      check_creds_iroh_alignment "aspen2" aspen2_creds,
      aspen2_creds_cfg.mappings == expected_aspen2_mappings,
      aspen2_creds.host.units."onix-creds-agent.service".sections.Service.LoadCredential
      == ["sealing-key:/var/lib/onix-creds-agent/sealing.key", "iroh-key:/var/lib/kiln-fleet/iroh-secret.key"],
      !(std.record.has_field "artifacts" aspen2_creds),
      credentials.assert_no_dangling_credentials aspen2_creds,
      credentials.assert_zero_clan_vars aspen2_creds,

      # Wave 24 + 25 + 27: aspen2's migrated services bind LoadCredential=...:/run/onix-creds/socket
      # with After/Wants=onix-creds-agent.socket and zero Clan vars/ artifacts
      check_socket_unit aspen2_kiln_agent "kiln-fleet-status-reporter.service" "iroh-key:/run/onix-creds/socket",
      check_socket_unit aspen2_tailscale "tailscaled-autoconnect.service" "tailscale-auth-key:/run/onix-creds/socket",
      check_socket_unit aspen2_users "user-password-brittonr.service" "user-password-hash:/run/onix-creds/socket",
      check_socket_unit aspen2_mesh_llm "mesh-llm-mesh-llm-private-inference.service" "invite-aspen1:/run/onix-creds/socket",
      check_socket_unit aspen2_mesh_llm "mesh-llm-mesh-llm-private-inference.service" "invite-aspen3:/run/onix-creds/socket",
      check_socket_unit aspen2_mesh_llm "mesh-llm-mesh-llm-private-inference.service" "invite-britton-desktop:/run/onix-creds/socket",
      check_socket_unit aspen2_borgbackup "borgbackup-job-aspen1.service" "borgbackup.repokey:/run/onix-creds/socket",
      check_socket_unit aspen2_borgbackup "borgbackup-job-aspen1.service" "borgbackup.ssh:/run/onix-creds/socket",
      check_socket_unit aspen2_grafana "grafana.service" "admin_password:/run/onix-creds/socket",
      check_socket_unit aspen2_grafana "grafana.service" "secret_key:/run/onix-creds/socket",
      !(std.record.has_field "mesh-llm-mesh-llm-private-inference-invites" aspen2_audit.merged_output.artifacts),
      !(std.record.has_field "borgbackup" aspen2_audit.merged_output.artifacts),
      !(std.record.has_field "grafana" aspen2_audit.merged_output.artifacts),

      # aspen3, britton-desktop, and britton-mac-pro 5-node direct-LAN Vault replication & live Iroh eid/key-source alignment
      aspen3_creds_cfg.vault_endpoints == expected_aspen3_vault_endpoints,
      desktop_creds_cfg.vault_endpoints == expected_desktop_vault_endpoints,
      mac_pro_creds_cfg.vault_endpoints == expected_mac_pro_vault_endpoints,
      check_replicated_vault "aspen3" aspen3_vault,
      check_replicated_vault "britton-desktop" desktop_vault,
      check_replicated_vault "britton-mac-pro" mac_pro_vault,
      check_creds_iroh_alignment "aspen3" aspen3_creds,
      check_creds_iroh_alignment "britton-desktop" desktop_creds,
      check_creds_iroh_alignment "britton-mac-pro" mac_pro_creds,
      # britton-mac-pro iroh-fleet inherits canonical 5-host default_peers
      std.array.length mac_pro_iroh_cfg.peers == 5,
      mac_pro_iroh_cfg.capabilities.verify_kvm == false,
      !(std.record.has_field "artifacts" mac_pro_creds),
      credentials.assert_zero_clan_vars mac_pro_creds,

      # Full host credential audits pass: aspen1 reduced from 24->18->3 non-service artifacts
      # (32->26->5 files: initrd-ssh, openssh, openssh-ca — ZERO service secrets left in Clan vars/!),
      # aspen2 stays at 4 non-service artifacts (berkeley-mono-font, initrd-ssh, openssh, openssh-ca —
      # ZERO service secrets left in Clan vars/!), britton-mac-pro stays zero Clan vars/
      aspen1_audit.passed,
      aspen1_audit.audited_artifacts == 3,
      aspen1_audit.audited_artifact_files == 5,
      (std.record.fields aspen1_audit.merged_output.artifacts |> std.array.sort std.string.compare)
      == ["initrd-ssh", "openssh", "openssh-ca"],
      aspen2_audit.passed,
      aspen2_audit.audited_artifacts == 4,
      aspen2_audit.audited_artifact_files == 6,
      (std.record.fields aspen2_audit.merged_output.artifacts |> std.array.sort std.string.compare)
      == ["berkeley-mono-font", "initrd-ssh", "openssh", "openssh-ca"],
      # Wave 29 + Wave 31: aspen2 onix-watchdog policy readiness, zero-service-Clan-vars invariant,
      # and exact required-unit / mapping-count alignment with `canary-cutover-aspen2.nu` Gates 3 & 5.
      std.is_string (std.serialize 'Json aspen2_watchdog_policy_preview),
      (
        aspen1_audit.merged_output.artifacts
        |> std.record.fields
        |> std.array.all (fun art => std.array.elem art allowed_non_service_artifacts)
      ),
      (
        aspen2_audit.merged_output.artifacts
        |> std.record.fields
        |> std.array.all (fun art => std.array.elem art allowed_non_service_artifacts)
      ),
      (
        aspen2_watchdog_policy_preview.checks
        |> std.array.filter (fun c => c.required)
        |> std.array.map (fun c => c.unit)
      )
      == canary_required_watchdog_units,
      (
        canary_host_managed_watchdog_units
        |> std.array.all (fun u =>
          std.record.has_field u aspen2_audit.merged_output.units
          && std.record.has_field u aspen1_audit.merged_output.units
        )
      ),
      std.array.length aspen2_creds_cfg.mappings == 10,
      std.array.length aspen1_creds_cfg.mappings == 34,
      aspen2_watchdog_policy_preview.grace_secs >= 10 && aspen2_watchdog_policy_preview.grace_secs <= 600,
      aspen2_watchdog_policy_preview.interval_secs <= aspen2_watchdog_policy_preview.grace_secs,
      std.array.all
        (fun c => c.timeout_secs > 0 && c.timeout_secs <= aspen2_watchdog_policy_preview.grace_secs)
        aspen2_watchdog_policy_preview.checks,
      std.array.any (fun c => c.required) aspen2_watchdog_policy_preview.checks,
      britton_mac_pro_audit.passed,
      britton_mac_pro_audit.zero_clan_vars_passed,
      britton_mac_pro_audit.audited_artifacts == 0,
      britton_mac_pro_audit.audited_artifact_files == 0,
    ]
    |> std.test.assert_all
  in
  let aspen2_catalog_lock_tests =
    let lock = import "host/aspen2-catalog.lock.ncl" in
    let aspen2_pkg_index = import "host/aspen2-packages.json" in
    let store_path_re = "^/(nix|mantle)/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+$" in
    let blake3_re = "^[0-9a-f]{64}$" in
    let sri_hash_re = "^(sha256|blake3)-[A-Za-z0-9+/]{43}=$" in
    let source_rev_re = "^[A-Za-z0-9._/@:+-]+$" in
    let allowed_entry_fields = ["blake3", "nar_hash", "outputs", "source_rev", "store_path", "system"] in
    let pkg_entries = std.record.to_array lock.packages in
    let all_entries_valid =
      pkg_entries
      |> std.array.all (fun pair =>
        let e = pair.value in
        let fields_ok =
          std.record.fields e
          |> std.array.all (fun f => std.array.elem f allowed_entry_fields)
        in
        fields_ok
        && std.is_string e.store_path
        && !(std.string.contains ".." e.store_path)
        && std.string.is_match store_path_re e.store_path
        && std.is_string e.blake3
        && std.string.is_match blake3_re e.blake3
        && e.system == 'X86_64Linux
        && std.is_string e.source_rev
        && std.string.length e.source_rev > 0
        && !(std.string.contains ".." e.source_rev)
        && std.string.is_match source_rev_re e.source_rev
        && std.is_string e.nar_hash
        && std.string.is_match sri_hash_re e.nar_hash
        && std.is_array e.outputs
        && std.array.length e.outputs > 0
      )
    in
    let aspen2_pkg_index_names = std.record.fields aspen2_pkg_index.packages in
    let index_parity_ok =
      aspen2_pkg_index_names
      |> std.array.all (fun name =>
        std.record.has_field name lock.packages
        && (std.record.get name lock.packages).store_path == std.record.get name aspen2_pkg_index.packages
      )
    in
    let aspen2_service_pkg_keys =
      host_inventory.instances
      |> std.record.values
      |> std.array.flat_map (fun inst_def =>
        if !(std.record.has_field inst_def.service service_catalog) then
          []
        else
          let mod = std.record.get inst_def.service service_catalog in
          if std.record.has_field "packages" mod.interface then
            mod.interface.packages |> std.array.map pkg_key
          else
            []
      )
    in
    let aspen2_unit_packages_covered =
      aspen2_service_pkg_keys
      |> std.array.all (fun name => std.record.has_field name lock.packages)
    in
    [
      (std.record.fields lock |> std.array.sort std.string.compare) == ["packages", "schema_version", "system"],
      lock.schema_version == 1,
      lock.system == 'X86_64Linux,
      std.array.length aspen2_pkg_index_names > 0,
      std.array.length pkg_entries >= std.array.length aspen2_pkg_index_names,
      all_entries_valid,
      index_parity_ok,
      std.array.length aspen2_service_pkg_keys > 0,
      aspen2_unit_packages_covered,
      lock.packages.aspen-vault.store_path == "/mantle/store/ymw27zs6xxfg9k7wwwx2rjjz5ll2vp6f-aspen-vault-0.1.0-ad3d7e728",
      lock.packages.onix-creds-agent.store_path == "/mantle/store/0wfqhjilhhf7v098x6wcwz9m80s633w7-onix-creds-agent-0.1.0-d25b09c5",
      lock.packages.kiln-fleet.store_path == "/mantle/store/99aplwwhfgf7n17hf7v4p7lpsb3zfbvj-kiln-fleet-27526747-x86_64",
      lock.packages.molten.store_path == "/mantle/store/2m4q97mg17d10vjj6jsqxc9chyq4347w-molten-765772f24-x86_64",
      lock.packages.tern.store_path == "/mantle/store/82myicdq3ir668garlgx1x31lif0zm4j-tern-1.0.0-x86_64-v2",
      lock.packages.chaoscontrol.store_path == "/mantle/store/an3nv6hfnx8hliq4pfnjm4g6iqg9pns7-chaoscontrol-5dfe649a-x86_64",
      lock.packages."noble-fleet-tcb".store_path == "/mantle/store/dh6f7g3yl5x7zvnbsdz5f2ax0yzfmlq9-noble-fleet-tcb-npkg-v3-74855007",
      lock.packages."noble-fleet-tcb".blake3 == "6b7d0233b132ec6532e8f2bfe56e83d5ae7d2b53c9ad096d05a69e664129c7d2",
      lock.packages."noble-fleet-tcb".nar_hash == "sha256-VR+3zJDoz0GfuMQVVkgML4jNeJhV2HHheJAwKtcIkzI=",
      lock.packages.mantle.store_path == "/mantle/store/0ax8fy0m1zsifwz16h9q1zwrssc28c0h-mantle-21cae555a-x86_64",
      lock.packages.mantle-bin.store_path == lock.packages.mantle.store_path,
      lock.packages.mantle-bin.blake3 == lock.packages.mantle.blake3,
      lock.packages."rust-minimal".store_path == "/mantle/store/lri70iq4dlwj5bc9a7y0wk3g5rx1dndj-rust-minimal-1.97.1",
      lock.packages.gcc.store_path == "/mantle/store/l5qkpzsr4gxvksh45b3nhxbkyr5cviar-gcc-wrapper-15.3.0",
      lock.packages.mold.store_path == "/mantle/store/1nlnb8sahkixcfy6v3wcmg7yir8a0npr-mold-unwrapped-wrapper-3.0.0",
      lock.packages."pkg-config".store_path == "/mantle/store/2l3a3fhc1nyp69mlq5ifb4mkb9mryb98-pkg-config-wrapper-0.29.2",
      lock.packages.cairn.store_path == "/mantle/store/x37qabfj71nzk5661f3x735nni4m96qk-cairn-0.1.0",
      lock.packages.lattice.store_path == "/mantle/store/mwqnyq525wpxn0jw6w7c06fq41l98z9m-lattice-0.1.0",
      lock.packages."iroh-news".store_path == "/mantle/store/w4rkw5w4vh3yxqbj22c91vsbqhh54c0p-iroh-news-1.0.0",
      lock.packages."herdr-core".store_path == "/mantle/store/vvgdsbpifc90gjb6sz75zhhfwr072rr3-herdr-core-0.1.19",
    ]
    |> std.test.assert_all
  in
  let aspen2_catalog_lock_json_export_tests =
    let lock = import "host/aspen2-catalog.lock.ncl" in
    let lock_json_text = std.serialize 'Json lock in
    let exported = std.deserialize 'Json lock_json_text in
    let store_path_re = "^/(nix|mantle)/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+$" in
    let blake3_re = "^[0-9a-f]{64}$" in
    let sri_hash_re = "^(sha256|blake3)-[A-Za-z0-9+/]{43}=$" in
    let source_rev_re = "^[A-Za-z0-9._/@:+-]+$" in
    let pkg_name_re = "^[A-Za-z0-9._+-]+$" in
    let canonical_system = fun raw =>
      if raw == "x86_64-linux" || raw == "X86_64Linux" then
        "x86_64-linux"
      else if raw == "aarch64-linux" || raw == "Aarch64Linux" then
        "aarch64-linux"
      else
        ""
    in
    let validate_catalog_lock_json = fun lock_doc expected_system =>
      let top_fields = std.record.fields lock_doc |> std.array.sort std.string.compare in
      let expected_canon = canonical_system expected_system in
      let doc_sys = if std.record.has_field "system" lock_doc && std.is_string lock_doc.system then canonical_system lock_doc.system else "" in
      if top_fields != ["packages", "schema_version", "system"] then
        'Error { message = "unexpected top-level catalog lock fields" }
      else if lock_doc.schema_version != 1 then
        'Error { message = "unsupported catalog lock schema_version (expected 1)" }
      else if doc_sys == "" then
        'Error { message = "unsupported catalog lock target system" }
      else if doc_sys != expected_canon then
        'Error { message = "cross-architecture mismatch: expected %{expected_canon}, found %{doc_sys}" }
      else
        let bad_entry =
          std.record.to_array lock_doc.packages
          |> std.array.fold_left
            (fun acc pair =>
              if acc != null then
                acc
              else
                let name = pair.field in
                let e = pair.value in
                let e_sys = if std.record.has_field "system" e && std.is_string e.system then canonical_system e.system else "" in
                if !(std.string.is_match pkg_name_re name) || std.string.contains ".." name then
                  "invalid package name '%{name}'"
                else if e_sys != expected_canon then
                  "cross-architecture mismatch for package '%{name}'"
                else if !(std.is_string e.store_path) || std.string.contains ".." e.store_path || !(std.string.is_match store_path_re e.store_path) then
                  "invalid store_path for package '%{name}'"
                else if !(std.is_string e.blake3) || !(std.string.is_match blake3_re e.blake3) then
                  "invalid blake3 digest for package '%{name}'"
                else if !(std.is_string e.source_rev) || std.string.contains ".." e.source_rev || !(std.string.is_match source_rev_re e.source_rev) then
                  "invalid source_rev for package '%{name}'"
                else if std.record.has_field "nar_hash" e && (!(std.is_string e.nar_hash) || !(std.string.is_match sri_hash_re e.nar_hash)) then
                  "invalid nar_hash for package '%{name}'"
                else
                  null
            )
            null
        in
        if bad_entry != null then 'Error { message = bad_entry } else 'Ok
    in
    let count_unique = fun xs =>
      let sorted = std.array.sort std.string.compare xs in
      (
        sorted
        |> std.array.fold_left
          (fun acc item =>
            if acc.prev == item then acc else { prev = item, n = acc.n + 1 }
          )
          { prev = "", n = 0 }
      ).n
    in
    let exported_entries = std.record.to_array exported.packages in
    let store_paths = exported_entries |> std.array.map (fun p => p.value.store_path) in
    let blake3_digests = exported_entries |> std.array.map (fun p => p.value.blake3) in
    let tampered_blake3_doc =
      std.record.update
        "packages"
        (
          std.record.update
            "aspen-vault"
            (std.record.update "blake3" "zccfa1ba017dfc89f697944a0a186fa7ba7003db30b6b1a4df8f87cfbdb506c9" exported.packages."aspen-vault")
            exported.packages
        )
        exported
    in
    let arch_mismatch_doc = std.record.update "system" "Aarch64Linux" exported in
    let entry_arch_mismatch_doc =
      std.record.update
        "packages"
        (
          std.record.update
            "aspen-vault"
            (std.record.update "system" "Aarch64Linux" exported.packages."aspen-vault")
            exported.packages
        )
        exported
    in
    let bad_schema_doc = std.record.update "schema_version" 2 exported in
    let traversal_path_doc =
      std.record.update
        "packages"
        (
          std.record.update
            "aspen-vault"
            (std.record.update "store_path" "/nix/store/yp05za4z4rpj03k0dir3q6raqvn4pb1z-../escape" exported.packages."aspen-vault")
            exported.packages
        )
        exported
    in
    [
      # Positive: Nickel -> JSON export round-trip matches `onix build --catalog` (catalog_lock.rs v1)
      std.is_string lock_json_text,
      exported.schema_version == 1,
      exported.system == "X86_64Linux",
      std.array.length exported_entries == std.array.length (std.record.fields lock.packages),
      count_unique store_paths == std.array.length exported_entries - 1,
      count_unique blake3_digests == std.array.length exported_entries - 1,
      !(std.record.has_field "aspen_vault_bin" host_inventory.instances."aspen-vault".roles.host.settings)
      || host_inventory.instances."aspen-vault".roles.host.settings.aspen_vault_bin
      == "%{exported.packages."aspen-vault".store_path}/bin/aspen-vault",
      onix.testing.assert_ok (validate_catalog_lock_json exported "x86_64-linux"),

      # Negative: fail-closed catalog lock validation invariants
      onix.testing.assert_error_contains (validate_catalog_lock_json tampered_blake3_doc "x86_64-linux") "invalid blake3 digest",
      onix.testing.assert_error_contains (validate_catalog_lock_json arch_mismatch_doc "x86_64-linux") "cross-architecture mismatch",
      onix.testing.assert_error_contains (validate_catalog_lock_json entry_arch_mismatch_doc "x86_64-linux") "cross-architecture mismatch",
      onix.testing.assert_error_contains (validate_catalog_lock_json bad_schema_doc "x86_64-linux") "unsupported catalog lock schema_version",
      onix.testing.assert_error_contains (validate_catalog_lock_json traversal_path_doc "x86_64-linux") "invalid store_path",
    ]
    |> std.test.assert_all
  in
  let aspen1_catalog_lock_tests =
    let lock = import "host/aspen1-catalog.lock.ncl" in
    let aspen1_pkg_index = import "host/aspen1-packages.json" in
    let store_path_re = "^/(nix|mantle)/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+$" in
    let blake3_re = "^[0-9a-f]{64}$" in
    let sri_hash_re = "^(sha256|blake3)-[A-Za-z0-9+/]{43}=$" in
    let source_rev_re = "^[A-Za-z0-9._/@:+-]+$" in
    let allowed_entry_fields = ["blake3", "nar_hash", "outputs", "source_rev", "store_path", "system"] in
    let pkg_entries = std.record.to_array lock.packages in
    let all_entries_valid =
      pkg_entries
      |> std.array.all (fun pair =>
        let e = pair.value in
        let fields_ok =
          std.record.fields e
          |> std.array.all (fun f => std.array.elem f allowed_entry_fields)
        in
        fields_ok
        && std.is_string e.store_path
        && !(std.string.contains ".." e.store_path)
        && std.string.is_match store_path_re e.store_path
        && std.is_string e.blake3
        && std.string.is_match blake3_re e.blake3
        && e.system == 'X86_64Linux
        && std.is_string e.source_rev
        && std.string.length e.source_rev > 0
        && !(std.string.contains ".." e.source_rev)
        && std.string.is_match source_rev_re e.source_rev
        && std.is_string e.nar_hash
        && std.string.is_match sri_hash_re e.nar_hash
        && std.is_array e.outputs
        && std.array.length e.outputs > 0
      )
    in
    let aspen1_pkg_index_names = std.record.fields aspen1_pkg_index.packages in
    let index_parity_ok =
      aspen1_pkg_index_names
      |> std.array.all (fun name =>
        std.record.has_field name lock.packages
        && (std.record.get name lock.packages).store_path == std.record.get name aspen1_pkg_index.packages
      )
    in
    let aspen1_service_pkg_keys =
      aspen1_host_inventory.instances
      |> std.record.values
      |> std.array.flat_map (fun inst_def =>
        if !(std.record.has_field inst_def.service service_catalog) then
          []
        else
          let mod = std.record.get inst_def.service service_catalog in
          if std.record.has_field "packages" mod.interface then
            mod.interface.packages |> std.array.map pkg_key
          else
            []
      )
    in
    let aspen1_unit_packages_covered =
      aspen1_service_pkg_keys
      |> std.array.all (fun name => std.record.has_field name lock.packages)
    in
    [
      (std.record.fields lock |> std.array.sort std.string.compare) == ["packages", "schema_version", "system"],
      lock.schema_version == 1,
      lock.system == 'X86_64Linux,
      std.array.length aspen1_pkg_index_names > 0,
      std.array.length pkg_entries >= std.array.length aspen1_pkg_index_names,
      all_entries_valid,
      index_parity_ok,
      std.array.length aspen1_service_pkg_keys > 0,
      aspen1_unit_packages_covered,
      lock.packages.aspen-vault.store_path == "/nix/store/ymw27zs6xxfg9k7wwwx2rjjz5ll2vp6f-aspen-vault-0.1.0-ad3d7e728",
      lock.packages.onix-creds-agent.store_path == "/nix/store/0wfqhjilhhf7v098x6wcwz9m80s633w7-onix-creds-agent-0.1.0-d25b09c5",
      lock.packages.kiln-fleet.store_path == "/nix/store/99aplwwhfgf7n17hf7v4p7lpsb3zfbvj-kiln-fleet-27526747-x86_64",
      lock.packages.molten.store_path == "/nix/store/2m4q97mg17d10vjj6jsqxc9chyq4347w-molten-765772f24-x86_64",
      lock.packages.tern.store_path == "/nix/store/82myicdq3ir668garlgx1x31lif0zm4j-tern-1.0.0-x86_64-v2",
      lock.packages.chaoscontrol.store_path == "/nix/store/an3nv6hfnx8hliq4pfnjm4g6iqg9pns7-chaoscontrol-5dfe649a-x86_64",
      lock.packages."noble-fleet-tcb".store_path == "/nix/store/dh6f7g3yl5x7zvnbsdz5f2ax0yzfmlq9-noble-fleet-tcb-npkg-v3-74855007",
      lock.packages.mantle.store_path == "/nix/store/0ax8fy0m1zsifwz16h9q1zwrssc28c0h-mantle-21cae555a-x86_64",
      lock.packages.mantle-bin.store_path == lock.packages.mantle.store_path,
      lock.packages.mantle-bin.blake3 == lock.packages.mantle.blake3,
      lock.packages."rust-minimal".store_path == "/nix/store/lri70iq4dlwj5bc9a7y0wk3g5rx1dndj-rust-minimal-1.97.1",
      lock.packages.gcc.store_path == "/nix/store/l5qkpzsr4gxvksh45b3nhxbkyr5cviar-gcc-wrapper-15.3.0",
      lock.packages.mold.store_path == "/nix/store/1nlnb8sahkixcfy6v3wcmg7yir8a0npr-mold-unwrapped-wrapper-3.0.0",
      lock.packages."pkg-config".store_path == "/nix/store/2l3a3fhc1nyp69mlq5ifb4mkb9mryb98-pkg-config-wrapper-0.29.2",
      lock.packages.cairn.store_path == "/nix/store/x37qabfj71nzk5661f3x735nni4m96qk-cairn-0.1.0",
      lock.packages.lattice.store_path == "/nix/store/mwqnyq525wpxn0jw6w7c06fq41l98z9m-lattice-0.1.0",
      lock.packages."herdr-core".store_path == "/nix/store/vvgdsbpifc90gjb6sz75zhhfwr072rr3-herdr-core-0.1.19",
      lock.packages.harmonia.store_path == "/nix/store/xr5gs4vlcvjlnickfwr198fw7x2c86c3-harmonia-3.3.0",
      lock.packages.postgresql.store_path == "/nix/store/yzkzb48wf1jj4b1hwg56ichrj9fqwj7a-postgresql-and-plugins-17.11",
      lock.packages.renews.store_path == "/nix/store/s95z3k03kl3k8zqsyvh9l33jqxhniczq-renews-1.0.0",
      lock.packages.iroh-news.store_path == "/nix/store/w4rkw5w4vh3yxqbj22c91vsbqhh54c0p-iroh-news-1.0.0",
      lock.packages.vaultwarden.store_path == "/nix/store/b8z1x27m9mqmg0pm3bpq2fqbcaqdp3c5-vaultwarden-1.37.5",
      lock.packages.radicle-node.store_path == "/nix/store/s2v6mkcgb2phqpmb5xq04hpwjf27v7zh-radicle-node-1.10.3",
      lock.packages.matrix-synapse.store_path == "/nix/store/31zny2vakydpislz2wpmdav5vfi9n973-matrix-synapse-1.164.2",
      lock.packages.slurm.store_path == "/nix/store/cr891p659wx8zv1mdyqj8qwsg0j88vq9-wrappedSlurm",
      lock.packages.searxng.store_path == "/nix/store/0dvxn44nm30aqvkjnrkwwi7w5hzx13ln-python3-3.14.8-env",
    ]
    |> std.test.assert_all
  in
  let aspen1_catalog_lock_json_export_tests =
    let lock = import "host/aspen1-catalog.lock.ncl" in
    let lock_json_text = std.serialize 'Json lock in
    let exported = std.deserialize 'Json lock_json_text in
    let store_path_re = "^/(nix|mantle)/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+$" in
    let blake3_re = "^[0-9a-f]{64}$" in
    let sri_hash_re = "^(sha256|blake3)-[A-Za-z0-9+/]{43}=$" in
    let source_rev_re = "^[A-Za-z0-9._/@:+-]+$" in
    let pkg_name_re = "^[A-Za-z0-9._+-]+$" in
    let canonical_system = fun raw =>
      if raw == "x86_64-linux" || raw == "X86_64Linux" then
        "x86_64-linux"
      else if raw == "aarch64-linux" || raw == "Aarch64Linux" then
        "aarch64-linux"
      else
        ""
    in
    let validate_catalog_lock_json = fun lock_doc expected_system =>
      let top_fields = std.record.fields lock_doc |> std.array.sort std.string.compare in
      let expected_canon = canonical_system expected_system in
      let doc_sys = if std.record.has_field "system" lock_doc && std.is_string lock_doc.system then canonical_system lock_doc.system else "" in
      if top_fields != ["packages", "schema_version", "system"] then
        'Error { message = "unexpected top-level catalog lock fields" }
      else if lock_doc.schema_version != 1 then
        'Error { message = "unsupported catalog lock schema_version (expected 1)" }
      else if doc_sys == "" then
        'Error { message = "unsupported catalog lock target system" }
      else if doc_sys != expected_canon then
        'Error { message = "cross-architecture mismatch: expected %{expected_canon}, found %{doc_sys}" }
      else
        let bad_entry =
          std.record.to_array lock_doc.packages
          |> std.array.fold_left
            (fun acc pair =>
              if acc != null then
                acc
              else
                let name = pair.field in
                let e = pair.value in
                let e_sys = if std.record.has_field "system" e && std.is_string e.system then canonical_system e.system else "" in
                if !(std.string.is_match pkg_name_re name) || std.string.contains ".." name then
                  "invalid package name '%{name}'"
                else if e_sys != expected_canon then
                  "cross-architecture mismatch for package '%{name}'"
                else if !(std.is_string e.store_path) || std.string.contains ".." e.store_path || !(std.string.is_match store_path_re e.store_path) then
                  "invalid store_path for package '%{name}'"
                else if !(std.is_string e.blake3) || !(std.string.is_match blake3_re e.blake3) then
                  "invalid blake3 digest for package '%{name}'"
                else if !(std.is_string e.source_rev) || std.string.contains ".." e.source_rev || !(std.string.is_match source_rev_re e.source_rev) then
                  "invalid source_rev for package '%{name}'"
                else if std.record.has_field "nar_hash" e && (!(std.is_string e.nar_hash) || !(std.string.is_match sri_hash_re e.nar_hash)) then
                  "invalid nar_hash for package '%{name}'"
                else
                  null
            )
            null
        in
        if bad_entry != null then 'Error { message = bad_entry } else 'Ok
    in
    let count_unique = fun xs =>
      let sorted = std.array.sort std.string.compare xs in
      (
        sorted
        |> std.array.fold_left
          (fun acc item =>
            if acc.prev == item then acc else { prev = item, n = acc.n + 1 }
          )
          { prev = "", n = 0 }
      ).n
    in
    let exported_entries = std.record.to_array exported.packages in
    let store_paths = exported_entries |> std.array.map (fun p => p.value.store_path) in
    let blake3_digests = exported_entries |> std.array.map (fun p => p.value.blake3) in
    let tampered_blake3_doc =
      std.record.update
        "packages"
        (
          std.record.update
            "aspen-vault"
            (std.record.update "blake3" "zccfa1ba017dfc89f697944a0a186fa7ba7003db30b6b1a4df8f87cfbdb506c9" exported.packages."aspen-vault")
            exported.packages
        )
        exported
    in
    let arch_mismatch_doc = std.record.update "system" "Aarch64Linux" exported in
    let entry_arch_mismatch_doc =
      std.record.update
        "packages"
        (
          std.record.update
            "aspen-vault"
            (std.record.update "system" "Aarch64Linux" exported.packages."aspen-vault")
            exported.packages
        )
        exported
    in
    let bad_schema_doc = std.record.update "schema_version" 2 exported in
    let traversal_path_doc =
      std.record.update
        "packages"
        (
          std.record.update
            "aspen-vault"
            (std.record.update "store_path" "/nix/store/yp05za4z4rpj03k0dir3q6raqvn4pb1z-../escape" exported.packages."aspen-vault")
            exported.packages
        )
        exported
    in
    [
      # Positive: Nickel -> JSON export round-trip matches `onix build --catalog` (catalog_lock.rs v1)
      std.is_string lock_json_text,
      exported.schema_version == 1,
      exported.system == "X86_64Linux",
      std.array.length exported_entries == std.array.length (std.record.fields lock.packages),
      count_unique store_paths == std.array.length exported_entries - 1,
      count_unique blake3_digests == std.array.length exported_entries - 1,
      aspen1_host_inventory.instances."aspen-vault".roles.host.settings.aspen_vault_bin
      == "%{exported.packages."aspen-vault".store_path}/bin/aspen-vault",
      onix.testing.assert_ok (validate_catalog_lock_json exported "x86_64-linux"),

      # Negative: fail-closed catalog lock validation invariants
      onix.testing.assert_error_contains (validate_catalog_lock_json tampered_blake3_doc "x86_64-linux") "invalid blake3 digest",
      onix.testing.assert_error_contains (validate_catalog_lock_json arch_mismatch_doc "x86_64-linux") "cross-architecture mismatch",
      onix.testing.assert_error_contains (validate_catalog_lock_json entry_arch_mismatch_doc "x86_64-linux") "cross-architecture mismatch",
      onix.testing.assert_error_contains (validate_catalog_lock_json bad_schema_doc "x86_64-linux") "unsupported catalog lock schema_version",
      onix.testing.assert_error_contains (validate_catalog_lock_json traversal_path_doc "x86_64-linux") "invalid store_path",
    ]
    |> std.test.assert_all
  in
  let p2p_builder_pool_host_wiring_tests =
    let aspen1_inst = aspen1_host_inventory.instances."p2p-builder-pool" in
    let aspen2_inst = host_inventory.instances."p2p-builder-pool" in
    let aspen1_out = eval_service "p2p-builder-pool-host" 'host "aspen1" "p2p-builder-pool" aspen1_inst.roles.host.settings in
    let aspen2_out = eval_service "p2p-builder-pool-host" 'host "aspen2" "p2p-builder-pool" aspen2_inst.roles.host.settings in
    let aspen1_svc = aspen1_out.host.units."p2p-builder-pool.service".sections.Service in
    let aspen2_svc = aspen2_out.host.units."p2p-builder-pool.service".sections.Service in
    [
      std.array.elem "p2p-builder-pool" aspen1_host_instance_names,
      std.array.elem "p2p-builder-pool" aspen2_host_instance_names,
      aspen1_inst.service == "p2p-builder-pool-host",
      aspen2_inst.service == "p2p-builder-pool-host",
      std.record.has_field "p2p-builder-pool.service" aspen1_audit.merged_output.units,
      std.record.has_field "p2p-builder-pool.service" aspen2_audit.merged_output.units,
      std.string.contains "--listen-port=7782 --peer-port=7782 --iroh-secret-key=/var/lib/kiln-mantle/cas/iroh-secret.key --peers-file=/etc/kiln/mantle-cas-peers.json --executor=mantle" aspen1_svc.ExecStart,
      std.string.contains "--builder-id=aspen1" aspen1_svc.ExecStart,
      std.string.contains "--builder-id=aspen2" aspen2_svc.ExecStart,
      std.string.contains "--lend --cpus=4 --memory=8G --jobs=2" aspen1_svc.ExecStart,
      std.string.contains "--lend --cpus=4 --memory=8G --jobs=2" aspen2_svc.ExecStart,
      aspen1_svc.CPUQuota == "400%",
      aspen1_svc.MemoryMax == "8G",
      aspen2_svc.CPUQuota == "400%",
      aspen2_svc.MemoryMax == "8G",
      aspen1_out.host.firewall.interfaces.enp191s0.allowed_udp_ports == [7782],
      aspen2_out.host.firewall.interfaces.enp191s0.allowed_udp_ports == [7782],
      !(std.record.has_field "artifacts" aspen1_out),
      !(std.record.has_field "artifacts" aspen2_out),
      credentials.assert_zero_clan_vars aspen1_out,
      credentials.assert_zero_clan_vars aspen2_out,
    ]
    |> std.test.assert_all
  in
  let swarm_worker_toolchain_tests =
    let aspen1_inst = aspen1_host_inventory.instances."swarm-worker-toolchain" in
    let aspen2_inst = host_inventory.instances."swarm-worker-toolchain" in
    let aspen1_out = eval_service "swarm-worker-toolchain" 'host "aspen1" "swarm-worker-toolchain" {} in
    let aspen2_out = eval_service "swarm-worker-toolchain" 'host "aspen2" "swarm-worker-toolchain" {} in
    let aspen1_lock = import "host/aspen1-catalog.lock.ncl" in
    let aspen2_lock = import "host/aspen2-catalog.lock.ncl" in
    let toolchain_pkgs = [
      "cairn",
      "gcc",
      "herdr-core",
      "iroh-news",
      "lattice",
      "mold",
      "pkg-config",
      "rust-minimal",
    ]
    in
    let expected_mock_paths = [
      "/nix/store/00000000000000000000000000000000-rust-minimal",
      "/nix/store/00000000000000000000000000000000-gcc",
      "/nix/store/00000000000000000000000000000000-mold",
      "/nix/store/00000000000000000000000000000000-pkg-config",
      "/nix/store/00000000000000000000000000000000-cairn",
      "/nix/store/00000000000000000000000000000000-lattice",
      "/nix/store/00000000000000000000000000000000-iroh-news",
      "/nix/store/00000000000000000000000000000000-herdr-core",
    ]
    in
    let strip_store_prefix = fun p =>
      std.string.replace "/mantle/store/" "" (std.string.replace "/nix/store/" "" p)
    in
    let catalogs_aligned =
      toolchain_pkgs
      |> std.array.all (fun name =>
        let e1 = std.record.get name aspen1_lock.packages in
        let e2 = std.record.get name aspen2_lock.packages in
        strip_store_prefix e1.store_path == strip_store_prefix e2.store_path
        && e1.blake3 == e2.blake3
        && e1.nar_hash == e2.nar_hash
      )
    in
    let fish1 = aspen1_out.host.files."fish/conf.d/swarm-worker-toolchain.fish".text in
    let fish2 = aspen2_out.host.files."fish/conf.d/swarm-worker-toolchain.fish".text in
    [
      std.array.elem "swarm-worker-toolchain" aspen1_host_instance_names,
      std.array.elem "swarm-worker-toolchain" aspen2_host_instance_names,
      aspen1_inst.service == "swarm-worker-toolchain",
      aspen2_inst.service == "swarm-worker-toolchain",
      aspen1_out.host.packages == expected_mock_paths,
      aspen2_out.host.packages == expected_mock_paths,
      aspen1_out.host.environment.CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER == "gcc",
      aspen1_out.host.environment.CC == "gcc",
      aspen1_out.host.environment.PKG_CONFIG == "pkg-config",
      aspen2_out.host.environment.CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER == "gcc",
      aspen2_out.host.environment.CC == "gcc",
      aspen2_out.host.environment.PKG_CONFIG == "pkg-config",
      std.string.contains "set -gx CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER gcc" fish1,
      std.string.contains "set -gx CC gcc" fish1,
      std.string.contains "set -gx PKG_CONFIG pkg-config" fish1,
      fish1 == fish2,
      !(std.array.any (fun pkg => pkg == "nix" || pkg == "nix-store") service_catalog.swarm-worker-toolchain.interface.packages),
      catalogs_aligned,
      !(std.record.has_field "artifacts" aspen1_out),
      !(std.record.has_field "artifacts" aspen2_out),
      credentials.assert_zero_clan_vars aspen1_out,
      credentials.assert_zero_clan_vars aspen2_out,
    ]
    |> std.test.assert_all
  in
  let aspen3_desktop_stack_tests =
    let mock_store = fun name => "/nix/store/00000000000000000000000000000000-%{name}" in
    let mock_runtime_out = {
      runtime = {
        bash = mock_store "bash",
        coreutils = mock_store "coreutils",
        findutils = mock_store "findutils",
        gnugrep = mock_store "gnugrep",
        gnused = mock_store "gnused",
        util_linux = mock_store "util-linux",
        util_linux_mount = mock_store "util-linux-mount",
        util_linux_login = mock_store "util-linux-login",
        kmod = mock_store "kmod",
        systemd = mock_store "systemd",
        switch_to_configuration = mock_store "switch-to-configuration",
        busybox_static = mock_store "busybox-static",
        initrd_fsck = mock_store "initrd-fsck",
        linux_pam = mock_store "linux-pam",
        nftables = mock_store "nftables",
      },
      boot = {
        root_device = "zroot/root",
        root_fs_type = "zfs",
      },
    }
    in
    let common_out = eval_service "host-common" 'host "aspen3" "host-common" {} in
    let extra_out = eval_service "host-extra" 'host "aspen3" "host-extra" {} in
    let gpu_out = eval_service "amd-gpu-runtime" 'host "aspen3" "amd-gpu-runtime" {} in
    let greetd_out = eval_service "greetd-niri" 'host "aspen3" "greetd-niri" {} in
    let audio_out = eval_service "audio-pipewire" 'host "aspen3" "audio-pipewire" {} in
    let wireless_out = eval_service "wireless-iwd-bluetooth" 'host "aspen3" "wireless-iwd-bluetooth" {} in
    let hw_out = eval_service "aspen3-hardware" 'host "aspen3" "aspen3-hardware" {} in
    let kanata_out = eval_service "kanata" 'host "aspen3" "kanata" {} in
    let chv_out = eval_service "cloud-hypervisor-host" 'host "aspen3" "cloud-hypervisor-host" {} in
    let sync_out = eval_service "syncthing" 'host "aspen3" "syncthing" {} in
    let merged =
      onix.host.merge [
        mock_runtime_out,
        common_out.host,
        extra_out.host,
        gpu_out.host,
        greetd_out.host,
        audio_out.host,
        wireless_out.host,
        hw_out.host,
        kanata_out.host,
        chv_out.host,
        sync_out.host,
      ]
    in
    let desktop_modules = [
      service_catalog.greetd-niri,
      service_catalog.audio-pipewire,
      service_catalog.wireless-iwd-bluetooth,
      service_catalog.aspen3-hardware,
      service_catalog.kanata,
      service_catalog.cloud-hypervisor-host,
      service_catalog.syncthing,
    ]
    in
    let has_nix_pkg = fun pkg_name =>
      pkg_name == "nix"
      || pkg_name == "nix-store"
      || std.string.is_match "^nix($|[-_])|[-_]nix$" pkg_name
    in
    [
      # Merged host stack composes cleanly with host-common, host-extra, and amd-gpu-runtime.
      std.record.has_field "greetd.service" merged.units,
      std.record.has_field "polkit.service" merged.units,
      std.record.has_field "rtkit-daemon.service" merged.units,
      std.record.has_field "audio-off.service" merged.units,
      std.record.has_field "iwd.service" merged.units,
      std.record.has_field "bluetooth.service" merged.units,
      std.record.has_field "avahi-daemon.service" merged.units,
      std.record.has_field "power-profiles-daemon.service" merged.units,
      std.record.has_field "aspen3-power-profile.service" merged.units,
      std.record.has_field "aspen3-tablet-mode.service" merged.units,
      std.record.has_field "mnt-usb4\\x2dnvme.mount" merged.units,
      std.record.has_field "mnt-usb4\\x2dnvme.automount" merged.units,
      std.record.has_field "herdr-iroh.service" merged.units,
      std.record.has_field "iroh-ssh.service" merged.units,
      std.record.has_field "kanata-default.service" merged.units,
      std.record.has_field "cloud-hypervisor-network.service" merged.units,
      std.record.has_field "dnsmasq.service" merged.units,
      std.record.has_field "syncthing.service" merged.units,
      std.record.has_field "pipewire.service" merged.user_units,
      std.record.has_field "wireplumber.service" merged.user_units,
      std.record.has_field "aspen3-tablet-mode.path" merged.user_units,
      std.array.elem "graphical-session.target" merged.upstream_user_units,
      std.array.elem "graphical-session-pre.target" merged.upstream_user_units,
      std.array.elem "xdg-desktop-autostart.target" merged.upstream_user_units,
      std.record.has_field "xdg/xdg-desktop-portal/portals.conf" merged.files,
      std.record.has_field "fonts/fonts.conf" merged.files,
      std.record.has_field "alsa/conf.d/49-pipewire-modules.conf" merged.files,
      std.record.has_field "greetd" merged.pam_services,
      std.record.has_field "70-aspen3-amdxdna.rules" merged.udev_rules,
      std.record.has_field "99-amd-gpu.rules" merged.udev_rules,
      std.record.has_field "99-kanata-uinput.rules" merged.udev_rules,
      std.record.has_field "kanata/default.kbd" merged.files,
      std.record.has_field "cloud-hypervisor/dnsmasq.conf" merged.files,
      std.record.has_field "security/limits.conf" merged.files,
      std.record.has_field "security/limits.d/20-pipewire-rt.conf" merged.files,
      std.record.has_field "security/limits.d/90-aspen3-xdna.conf" merged.files,
      merged.groups.render.gid == 303,
      merged.groups.video.gid == 26,
      merged.groups.input.gid == 174,
      merged.groups.uinput.gid == 978,
      std.array.elem "uinput" merged.kernel.modules,
      std.array.elem "kvm-amd" merged.kernel.modules,
      std.array.elem "tun" merged.kernel.modules,
      merged.firewall.interfaces."br-chv".allowed_udp_ports == [67],
      std.array.elem 22000 merged.firewall.allowed_tcp_ports,
      std.array.elem 21027 merged.firewall.allowed_udp_ports,
      # Zero Nix packages & zero Clan vars across all 7 desktop/workstation modules.
      desktop_modules |> std.array.all (fun m => !(std.array.any has_nix_pkg m.interface.packages)),
      credentials.assert_zero_clan_vars greetd_out,
      credentials.assert_zero_clan_vars audio_out,
      credentials.assert_zero_clan_vars wireless_out,
      credentials.assert_zero_clan_vars hw_out,
      credentials.assert_zero_clan_vars kanata_out,
      credentials.assert_zero_clan_vars chv_out,
      credentials.assert_zero_clan_vars sync_out,
    ]
    |> std.test.assert_all
  in
  let aspen3_catalog_lock_tests =
    let lock = import "host/aspen3-catalog.lock.ncl" in
    let aspen3_pkg_index = import "host/aspen3-packages.json" in
    let store_path_re = "^/(nix|mantle)/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+$" in
    let blake3_re = "^[0-9a-f]{64}$" in
    let sri_hash_re = "^(sha256|blake3)-[A-Za-z0-9+/]{43}=$" in
    let source_rev_re = "^[A-Za-z0-9._/@:+-]+$" in
    let allowed_entry_fields = ["blake3", "nar_hash", "outputs", "source_rev", "store_path", "system"] in
    let pkg_entries = std.record.to_array lock.packages in
    let all_entries_valid =
      pkg_entries
      |> std.array.all (fun pair =>
        let e = pair.value in
        let fields_ok =
          std.record.fields e
          |> std.array.all (fun f => std.array.elem f allowed_entry_fields)
        in
        fields_ok
        && std.is_string e.store_path
        && !(std.string.contains ".." e.store_path)
        && std.string.is_match store_path_re e.store_path
        && std.is_string e.blake3
        && std.string.is_match blake3_re e.blake3
        && e.system == 'X86_64Linux
        && std.is_string e.source_rev
        && std.string.length e.source_rev > 0
        && !(std.string.contains ".." e.source_rev)
        && std.string.is_match source_rev_re e.source_rev
        && std.is_string e.nar_hash
        && std.string.is_match sri_hash_re e.nar_hash
        && std.is_array e.outputs
        && std.array.length e.outputs > 0
      )
    in
    let aspen3_pkg_index_names = std.record.fields aspen3_pkg_index.packages in
    let index_parity_ok =
      aspen3_pkg_index_names
      |> std.array.all (fun name =>
        std.record.has_field name lock.packages
        && (std.record.get name lock.packages).store_path == std.record.get name aspen3_pkg_index.packages
      )
    in
    let aspen3_service_pkg_keys =
      aspen3_host_inventory.instances
      |> std.record.values
      |> std.array.flat_map (fun inst_def =>
        if !(std.record.has_field inst_def.service service_catalog) then
          []
        else
          let mod = std.record.get inst_def.service service_catalog in
          let iface_pkgs =
            if std.record.has_field "packages" mod.interface then
              mod.interface.packages |> std.array.map pkg_key
            else
              []
          in
          let iface_host_pkgs =
            if std.record.has_field "host_packages" mod.interface then
              mod.interface.host_packages |> std.array.map pkg_key
            else
              []
          in
          iface_pkgs @ iface_host_pkgs
      )
    in
    let aspen3_unit_packages_covered =
      aspen3_service_pkg_keys
      |> std.array.all (fun name => std.record.has_field name lock.packages)
    in
    [
      (std.record.fields lock |> std.array.sort std.string.compare) == ["packages", "schema_version", "system"],
      lock.schema_version == 1,
      lock.system == 'X86_64Linux,
      std.array.length aspen3_pkg_index_names > 0,
      std.array.length pkg_entries >= std.array.length aspen3_pkg_index_names,
      all_entries_valid,
      index_parity_ok,
      std.array.length aspen3_service_pkg_keys > 0,
      aspen3_unit_packages_covered,
      # Strict zero-Nix invariant on aspen3 package index & catalog lock
      !(std.record.has_field "nix" aspen3_pkg_index.packages),
      !(std.record.has_field "nix-store" aspen3_pkg_index.packages),
      !(std.record.has_field "nix" lock.packages),
      !(std.record.has_field "nix-store" lock.packages),
      # ZFS root + /nix-on-ZFS kernel/user packages present & pinned to 6.18.60
      std.string.contains "linux-6.18.60" lock.packages.kernel.store_path,
      std.string.contains "linux-6.18.60-modules" lock.packages."kernel-modules".store_path,
      std.string.contains "zfs-user-" lock.packages.zfs.store_path,
      std.string.contains "zfs-kernel-" lock.packages."zfs-kernel-modules".store_path,
      std.string.contains "6.18.60" lock.packages."zfs-kernel-modules".store_path,
      # Cutover services & kiln-fleet@9a695131 Raft standby fix pinned
      std.string.contains "kanata-" lock.packages.kanata.store_path,
      std.string.contains "syncthing-" lock.packages.syncthing.store_path,
      std.string.contains "cloud-hypervisor-" lock.packages."cloud-hypervisor".store_path,
      std.string.contains "dnsmasq-" lock.packages.dnsmasq.store_path,
      lock.packages."kiln-fleet".store_path == "/mantle/store/99aplwwhfgf7n17hf7v4p7lpsb3zfbvj-kiln-fleet-27526747-x86_64",
      lock.packages."noble-fleet-tcb".store_path == "/mantle/store/dh6f7g3yl5x7zvnbsdz5f2ax0yzfmlq9-noble-fleet-tcb-npkg-v3-74855007",
      lock.packages.tern.store_path == "/mantle/store/82myicdq3ir668garlgx1x31lif0zm4j-tern-1.0.0-x86_64-v2",
      lock.packages.chaoscontrol.store_path == "/mantle/store/gx45rfbg6svbkfxd2bwxx329z82lhw7a-chaoscontrol-f2383d92-x86_64",
      std.record.has_field "kanata-default.service" aspen3_audit.merged_output.units,
      std.record.has_field "syncthing.service" aspen3_audit.merged_output.units,
      std.record.has_field "cloud-hypervisor-network.service" aspen3_audit.merged_output.units,
      std.record.has_field "dnsmasq.service" aspen3_audit.merged_output.units,
      std.record.has_field "power-profiles-daemon.service" aspen3_audit.merged_output.units,
      std.record.has_field "network-addresses-eth0.service" aspen3_audit.merged_output.units,
      std.array.elem "user-password-brittonr.service" aspen3_audit.merged_output.units."greetd.service".sections.Unit.After,
      std.array.elem "aspen-vault.service" aspen3_audit.merged_output.units."user-password-brittonr.service".sections.Unit.After,
      std.record.has_field "xwayland-satellite" lock.packages,
      std.record.has_field "socat" lock.packages,
      std.record.has_field "diffutils" lock.packages,
      # Option A zero-Nix Home Manager desktop bridge + graduated gawk pinned & wired on aspen3 (100% /mantle/store)
      lock.packages.gawk.store_path == "/mantle/store/h96s16mjssibkvk62pvmfm3lwfc3wnwp-gawk-5.4.1",
      lock.packages."home-manager-activation".store_path == "/mantle/store/blysg042ns5cv64kvbn3sxq6f0pg6bwc-onixos-home-manager-activation",
      lock.packages."home-manager-profile".store_path == "/mantle/store/5a6w1l4q79l7kffy7axjf4rl2dxiiqlc-user-environment",
      lock.packages."graphics-drivers-32bit".store_path == "/mantle/store/r81nbag07i44pp1xfhjm8jly5r918l9i-graphics-drivers-32bit",
      std.record.has_field "home-manager-profile-brittonr.service" aspen3_audit.merged_output.units,
      std.record.has_field "home-manager-brittonr.service" aspen3_audit.merged_output.units,
      aspen3_host_inventory.instances."greetd-niri".roles.host.settings.link_home_manager_profile == false,
      aspen3_host_inventory.instances."hm-aspen3".roles.default.settings.username == "brittonr",
      std.array.elem "gawk" aspen3_host_inventory.instances."hm-aspen3".roles.default.settings.extra_system_packages,
      lock.packages.mantle-bin.store_path == lock.packages.mantle.store_path,
      lock.packages.mantle-bin.blake3 == lock.packages.mantle.blake3,
      # 100.0% pure /mantle/store invariant on aspen3 (180/180 catalog entries, 0 /nix/store paths)
      (pkg_entries |> std.array.all (fun pair => std.string.is_match "^/mantle/store/" pair.value.store_path)),
      lock.packages.mantle.store_path == "/mantle/store/q45v63acxndsl5cnv4vgbmn5q6mbcx29-mantle-f71b6fe4a-x86_64",
      lock.packages.onix.store_path == "/mantle/store/9dyb3bvss2cx9crqkk1g27aybymrvsil-onix-158757d6-x86_64",
      lock.packages.systemd.store_path == "/mantle/store/6qqq5prql4952z0wfm5ymjfr7cx4ab7z-systemd-262",
      lock.packages.kernel.store_path == "/mantle/store/3gdls3p9zs0zhm8053gpias7s705d150-linux-6.18.60",
      lock.packages."kernel-modules".store_path == "/mantle/store/718gy34dy9dsc3bv669agsfwz2a9z1qc-linux-6.18.60-modules",
      lock.packages."zfs-kernel-modules".store_path == "/mantle/store/ra3d62i6dg1m07a5nmfiaxrz2acx2gj5-zfs-kernel-2.4.4-6.18.60",
      lock.packages."linux-firmware".store_path == "/mantle/store/gazv1aykmk2ailmryxggzd4zf8bin3ly-linux-firmware-20261019",
      lock.packages."microcode-amd".store_path == "/mantle/store/8zilih1lhzg011h2v6107654d3rrfbk1-amd-ucode-20261019",
      lock.packages."switch-to-configuration".store_path == "/mantle/store/ywm4hn4cgx2ngbnchbzgqbqr22qlqc74-switch-to-configuration-0.1.0",
      lock.packages."nix-ld-libraries".store_path == "/mantle/store/98g4z199f2dwiwwhg8k0g290fi9fqy2b-ld-library-path",
      lock.packages.brightnessctl.store_path == "/mantle/store/hcsyy2ns0ljjqzxs3ck4c6dnj925048m-brightnessctl-0.5.1",
      lock.packages.niri.store_path == "/mantle/store/aifsc6h2x918j0xk3451l9axv9p8d8yz-niri-7f81a7f",
      lock.packages.zfs.store_path == "/mantle/store/lz1snr2xkdakmmyghc0avl9lwvhjngnz-zfs-user-2.4.4",
      lock.packages."radicle-node".store_path == "/mantle/store/s2v6mkcgb2phqpmb5xq04hpwjf27v7zh-radicle-node-1.10.3",
      lock.packages.scx.store_path == "/mantle/store/xbnnpjf14bi902a0zm42b4g4f4i3jdsd-scx_full-1.1.4",
      lock.packages.curl.store_path == "/mantle/store/5lpg7j8y8lf8c4zv318yi4rmgyn5yhip-curl-8.22.0-bin",
      lock.packages.git.store_path == "/mantle/store/xgw813vgzl2q0696sq45adpj0xd690jq-git-2.56.0",
      lock.packages.tailscale.store_path == "/mantle/store/as28f0vrmbf5anr3npn7j5szf44cbijv-tailscale-1.104.5",
      lock.packages."aspen-vault".store_path == "/mantle/store/ymw27zs6xxfg9k7wwwx2rjjz5ll2vp6f-aspen-vault-0.1.0-ad3d7e728",
      lock.packages."onix-creds-agent".store_path == "/mantle/store/0wfqhjilhhf7v098x6wcwz9m80s633w7-onix-creds-agent-0.1.0-d25b09c5",
      lock.packages.coreutils.store_path == "/mantle/store/cb987zkxvsv0490753ilrvn5yk7ylgxi-coreutils-9.12",
      lock.packages.nushell.store_path == "/mantle/store/6b4d726srsg3qf769lvs5dls80ll4fa7-nushell-0.116.1",
      lock.packages.nickel.store_path == "/mantle/store/pac5iqpjwzikq5gagg3vp3bcr6fj6ahh-nickel-1.18.0",
      lock.packages.jq.store_path == "/mantle/store/9l0j15jg8634hkb6d4c9y95mpxl0nhrd-jq-1.8.2-bin",
      lock.packages.sops.store_path == "/mantle/store/nmqvis52z28q1c4ajli2rybawxn8vqai-sops-3.13.3",
      aspen3_host_inventory.instances."aspen-vault".roles.host.settings.aspen_vault_bin
      == "/mantle/store/ymw27zs6xxfg9k7wwwx2rjjz5ll2vp6f-aspen-vault-0.1.0-ad3d7e728/bin/aspen-vault",
      aspen3_host_inventory.instances."onixos-rescue-iroh".roles.host.settings.rescue_source_bin
      == "/mantle/store/zfj6fnlv8d1d0wcsfj87hwhz399hg17c-onixos-rescue-static-ea4f7410-x86_64/bin/onixos-rescue",
    ]
    |> std.test.assert_all
  in
  let britton_desktop_p0_stack_tests =
    let common_out = eval_service "host-common" 'host "britton-desktop" "host-common" {} in
    let extra_out = eval_service "host-extra" 'host "britton-desktop" "host-extra" {} in
    let coord_out = eval_service "kiln-fleet-coordinator" 'host "britton-desktop" "kiln-fleet-coordinator" {} in
    let factory_out = eval_service "kiln-factory" 'host "britton-desktop" "kiln-factory" {} in
    let proxy_out = eval_service "traefik-tailnet-proxy" 'host "britton-desktop" "traefik-tailnet-proxy" {} in
    let underclass_out = eval_service "underclass-gateway" 'host "britton-desktop" "underclass-gateway" {} in
    let storage_out = eval_service "britton-desktop-storage" 'host "britton-desktop" "britton-desktop-storage" {} in
    let all_outputs = [
      common_out,
      extra_out,
      coord_out,
      factory_out,
      proxy_out,
      underclass_out,
      storage_out,
    ]
    in
    let base_runtime_stub = {
      runtime = {
        bash = "/nix/store/00000000000000000000000000000000-bash",
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        findutils = "/nix/store/00000000000000000000000000000000-findutils",
        gnugrep = "/nix/store/00000000000000000000000000000000-gnugrep",
        gnused = "/nix/store/00000000000000000000000000000000-gnused",
        util_linux = "/nix/store/00000000000000000000000000000000-util-linux-bin",
        util_linux_mount = "/nix/store/00000000000000000000000000000000-util-linux-mount",
        util_linux_login = "/nix/store/00000000000000000000000000000000-util-linux-login",
        kmod = "/nix/store/00000000000000000000000000000000-kmod",
        systemd = "/nix/store/00000000000000000000000000000000-systemd",
        switch_to_configuration = "/nix/store/00000000000000000000000000000000-switch-to-configuration",
        busybox_static = "/nix/store/00000000000000000000000000000000-busybox",
        initrd_fsck = "/nix/store/00000000000000000000000000000000-e2fsprogs",
        linux_pam = "/nix/store/00000000000000000000000000000000-linux-pam",
        nftables = "/nix/store/00000000000000000000000000000000-nftables",
      },
      boot = {
        root_device = "UUID=00000000-0000-0000-0000-000000000000",
        root_fs_type = "ext4",
      },
    }
    in
    let merged =
      (onix.host.merge ([base_runtime_stub] @ (all_outputs |> std.array.map (fun o => o.host))))
      | onix.host.HostOutput
    in
    let p0_service_names = [
      "britton-desktop-storage",
      "kiln-factory",
      "kiln-fleet-coordinator",
      "traefik-tailnet-proxy",
      "underclass-gateway",
    ]
    in
    let has_forbidden_nix_pkg = fun pkg =>
      pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg
    in
    let no_nix_pkgs =
      p0_service_names
      |> std.array.all (fun name =>
        let mod = std.record.get name service_catalog in
        !(std.array.any has_forbidden_nix_pkg mod.interface.packages)
      )
    in
    let defaults_json_serializable =
      p0_service_names
      |> std.array.all (fun name =>
        let mod = std.record.get name service_catalog in
        std.is_string (std.serialize 'Json mod.interface.roles.host)
      )
    in
    [
      # Zero-Nix, JSON-serializable defaults, and zero-Clan-vars across all 5 P0 modules
      no_nix_pkgs,
      defaults_json_serializable,
      credentials.assert_zero_clan_vars { host = merged },
      credentials.assert_no_dangling_credentials { host = merged },
      all_outputs |> std.array.all (fun o => !(std.record.has_field "artifacts" o)),

      # Zero-conflict merge preserves host-common + host-extra + all 5 P0 modules
      std.record.has_field "nscd.service" merged.units,
      std.record.has_field "polkit.service" merged.units,
      std.record.has_field "tmp.mount" merged.units,
      std.string.contains "What=datapool/tmp" merged.dropins."tmp.mount"."10-datapool-tmp.conf",
      std.record.has_field "kiln-fleet.service" merged.units,
      std.record.has_field "herdr-kiln.service" merged.units,
      std.record.has_field "kiln-worker-daemon.service" merged.units,
      std.record.has_field "kiln-web-service.service" merged.units,
      std.record.has_field "kiln-mantle-bundle-seed.service" merged.units,
      std.record.has_field "kiln-factory-dns.service" merged.units,
      std.record.has_field "traefik.service" merged.units,
      std.record.has_field "collie-serve.service" merged.units,
      std.record.has_field "radicle-ci-reports.service" merged.units,
      std.record.has_field "ddclient-private.service" merged.units,
      std.record.has_field "underclass.service" merged.units,
      std.record.has_field "underclass-mesh-gateway.service" merged.units,
      std.record.has_field "zfs-import-datapool.service" merged.units,
      std.record.has_field "zfs-mount.service" merged.units,
      std.record.has_field "cargo-target-prune.service" merged.units,
      std.record.has_field "agents.slice" merged.units,
      std.record.has_field "user-1555.slice" merged.units,
      std.record.has_field "chronyd.service" merged.units,
      std.record.has_field "wakeonlan-enp13s0.service" merged.units,

      # Cross-module integration: Traefik file-provider dir has both fragments, sudoers.d has both drop-ins
      std.record.has_field "traefik/static.yaml" merged.files,
      std.record.has_field "traefik/dynamic/tailnet-proxy.yaml" merged.files,
      std.record.has_field "traefik/dynamic/kiln-factory.yaml" merged.files,
      std.record.has_field "sudoers" merged.files,
      std.record.has_field "sudoers.d/kiln-fleet-coordinator" merged.files,
      std.record.has_field "sudoers.d/kiln-factory" merged.files,
      merged.files."systemd/system/sleep.target".link == "/dev/null",
      merged.files."fuse.conf".text == "user_allow_other\n",
      merged.wrappers.fusermount3.setuid,

      # Merged firewall & kernel params
      merged.firewall.enable,
      merged.firewall.interfaces.enp13s0.allowed_udp_ports == [9421, 9420],
      merged.firewall.interfaces.tailscale0.allowed_tcp_ports == [80, 443],
      std.array.elem "zfs.zfs_arc_max=10737418240" merged.kernel.params,
      std.array.elem "zfs.zfs_bclone_enabled=0" merged.kernel.params,
    ]
    |> std.test.assert_all
  in
  let britton_desktop_p0_p1_stack_tests =
    let common_out = eval_service "host-common" 'host "britton-desktop" "host-common" {} in
    let extra_out = eval_service "host-extra" 'host "britton-desktop" "host-extra" {} in
    let coord_out = eval_service "kiln-fleet-coordinator" 'host "britton-desktop" "kiln-fleet-coordinator" {} in
    let factory_out = eval_service "kiln-factory" 'host "britton-desktop" "kiln-factory" {} in
    let proxy_out = eval_service "traefik-tailnet-proxy" 'host "britton-desktop" "traefik-tailnet-proxy" {} in
    let underclass_out = eval_service "underclass-gateway" 'host "britton-desktop" "underclass-gateway" {} in
    let storage_out = eval_service "britton-desktop-storage" 'host "britton-desktop" "britton-desktop-storage" {} in
    let rustfs_out = eval_service "rustfs-celld-kache" 'host "britton-desktop" "rustfs-celld-kache" {} in
    let tt_out = eval_service "tenstorrent-p150x2" 'host "britton-desktop" "tenstorrent-p150x2" {} in
    let ci_out = eval_service "kiln-aspen-ci" 'host "britton-desktop" "kiln-aspen-ci" {} in
    let chv_out = eval_service "cloud-hypervisor-host" 'host "britton-desktop" "cloud-hypervisor-host" {} in
    let sync_out = eval_service "syncthing" 'host "britton-desktop" "syncthing" {} in
    let stream_out = eval_service "aspen-direct-stream" 'host "britton-desktop" "aspen-direct-stream" {} in
    let all_outputs = [
      common_out,
      extra_out,
      coord_out,
      factory_out,
      proxy_out,
      underclass_out,
      storage_out,
      rustfs_out,
      tt_out,
      ci_out,
      chv_out,
      sync_out,
      stream_out,
    ]
    in
    let base_runtime_stub = {
      runtime = {
        bash = "/nix/store/00000000000000000000000000000000-bash",
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        findutils = "/nix/store/00000000000000000000000000000000-findutils",
        gnugrep = "/nix/store/00000000000000000000000000000000-gnugrep",
        gnused = "/nix/store/00000000000000000000000000000000-gnused",
        util_linux = "/nix/store/00000000000000000000000000000000-util-linux-bin",
        util_linux_mount = "/nix/store/00000000000000000000000000000000-util-linux-mount",
        util_linux_login = "/nix/store/00000000000000000000000000000000-util-linux-login",
        kmod = "/nix/store/00000000000000000000000000000000-kmod",
        systemd = "/nix/store/00000000000000000000000000000000-systemd",
        switch_to_configuration = "/nix/store/00000000000000000000000000000000-switch-to-configuration",
        busybox_static = "/nix/store/00000000000000000000000000000000-busybox",
        initrd_fsck = "/nix/store/00000000000000000000000000000000-e2fsprogs",
        linux_pam = "/nix/store/00000000000000000000000000000000-linux-pam",
        nftables = "/nix/store/00000000000000000000000000000000-nftables",
      },
      boot = {
        root_device = "UUID=00000000-0000-0000-0000-000000000000",
        root_fs_type = "ext4",
      },
    }
    in
    let merged =
      (onix.host.merge ([base_runtime_stub] @ (all_outputs |> std.array.map (fun o => o.host))))
      | onix.host.HostOutput
    in
    let p1_service_names = [
      "aspen-direct-stream",
      "cloud-hypervisor-host",
      "kiln-aspen-ci",
      "rustfs-celld-kache",
      "syncthing",
      "tenstorrent-p150x2",
    ]
    in
    let has_forbidden_nix_pkg = fun pkg =>
      pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg
    in
    let no_nix_pkgs =
      p1_service_names
      |> std.array.all (fun name =>
        let mod = std.record.get name service_catalog in
        !(std.array.any has_forbidden_nix_pkg mod.interface.packages)
      )
    in
    let defaults_json_serializable =
      p1_service_names
      |> std.array.all (fun name =>
        let mod = std.record.get name service_catalog in
        std.is_string (std.serialize 'Json mod.interface.roles.host)
      )
    in
    [
      # Zero-Nix, JSON-serializable defaults, and zero-Clan-vars across all 13 composed modules
      no_nix_pkgs,
      defaults_json_serializable,
      credentials.assert_zero_clan_vars { host = merged },
      credentials.assert_no_dangling_credentials { host = merged },
      all_outputs |> std.array.all (fun o => !(std.record.has_field "artifacts" o)),

      # Zero-conflict composition of P0 + P1 units
      std.record.has_field "kiln-fleet.service" merged.units,
      std.record.has_field "kiln-web-service.service" merged.units,
      std.record.has_field "traefik.service" merged.units,
      std.record.has_field "radicle-ci-reports.service" merged.units,
      std.record.has_field "radicle-ci-broker.service" merged.units,
      std.record.has_field "radicle-seaglass-replicate.service" merged.units,
      std.record.has_field "kiln-aspen-canary-host.service" merged.units,
      std.record.has_field "kiln-aspen-radicle-ci-host.service" merged.units,
      std.record.has_field "rustfs.service" merged.units,
      std.record.has_field "rustfs-authority-backup.service" merged.units,
      std.record.has_field "drift-rustfs-provision.service" merged.units,
      std.record.has_field "kache-rustfs.service" merged.units,
      std.record.has_field "celld.service" merged.units,
      std.record.has_field "celld-site.service" merged.units,
      std.record.has_field "celld-site-ingress.service" merged.units,
      std.record.has_field "qwen38-p150x2.service" merged.units,
      std.record.has_field "tt-model-lease-reconcile.service" merged.units,
      std.record.has_field "tt-vibethinker-benchmark.service" merged.units,
      std.record.has_field "llamacpp-server-supra-router.service" merged.units,
      std.record.has_field "cloud-hypervisor-network.service" merged.units,
      std.record.has_field "dnsmasq.service" merged.units,
      std.record.has_field "syncthing.service" merged.units,
      std.record.has_field "pi-branchfs-sync.service" merged.units,

      # Merged firewall tables, rules, ports, kernel modules, udev rules, and sudoers.d drop-ins
      std.record.has_field "inet cloud-hypervisor-forward" merged.firewall.extra_tables,
      std.record.has_field "ip cloud-hypervisor-nat" merged.firewall.extra_tables,
      std.array.elem "iifname { \"enp13s0\" } ip saddr 192.168.1.0/24 udp dport 47923 counter accept comment \"aspen direct stream: LAN peers aspen1 aspen2 aspen3 britton-mac-pro\"" merged.firewall.extra_input_rules,
      merged.firewall.interfaces."br-chv".allowed_udp_ports == [67],
      std.array.elem 22000 merged.firewall.allowed_tcp_ports,
      std.array.elem 21027 merged.firewall.allowed_udp_ports,
      std.array.elem 39000 merged.firewall.interfaces.tailscale0.allowed_tcp_ports,
      std.array.elem 32110 merged.firewall.interfaces.tailscale0.allowed_tcp_ports,
      std.array.elem "zfs" merged.kernel.modules,
      std.array.elem "tenstorrent" merged.kernel.modules,
      std.array.elem "kvm-amd" merged.kernel.modules,
      std.array.elem "tun" merged.kernel.modules,
      std.record.has_field "99-britton-desktop-devices.rules" merged.udev_rules,
      std.record.has_field "99-tenstorrent.rules" merged.udev_rules,
      std.record.has_field "sudoers.d/tenstorrent-p150x2" merged.files,
    ]
    |> std.test.assert_all
  in
  let britton_desktop_catalog_lock_tests =
    let lock = import "host/britton-desktop-catalog.lock.ncl" in
    let desktop_pkg_index = import "host/britton-desktop-packages.json" in
    let store_path_re = "^/(nix|mantle)/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+$" in
    let blake3_re = "^[0-9a-f]{64}$" in
    let sri_hash_re = "^(sha256|blake3)-[A-Za-z0-9+/]{43}=$" in
    let source_rev_re = "^[A-Za-z0-9._/@:+-]+$" in
    let allowed_entry_fields = ["blake3", "nar_hash", "outputs", "source_rev", "store_path", "system"] in
    let pkg_entries = std.record.to_array lock.packages in
    let all_entries_valid =
      pkg_entries
      |> std.array.all (fun pair =>
        let e = pair.value in
        let fields_ok =
          std.record.fields e
          |> std.array.all (fun f => std.array.elem f allowed_entry_fields)
        in
        fields_ok
        && std.is_string e.store_path
        && !(std.string.contains ".." e.store_path)
        && std.string.is_match store_path_re e.store_path
        && std.is_string e.blake3
        && std.string.is_match blake3_re e.blake3
        && e.system == 'X86_64Linux
        && std.is_string e.source_rev
        && std.string.length e.source_rev > 0
        && !(std.string.contains ".." e.source_rev)
        && std.string.is_match source_rev_re e.source_rev
        && std.is_string e.nar_hash
        && std.string.is_match sri_hash_re e.nar_hash
        && std.is_array e.outputs
        && std.array.length e.outputs > 0
      )
    in
    let desktop_pkg_index_names = std.record.fields desktop_pkg_index.packages in
    let index_parity_ok =
      desktop_pkg_index_names
      |> std.array.all (fun name =>
        std.record.has_field name lock.packages
        && (std.record.get name lock.packages).store_path == std.record.get name desktop_pkg_index.packages
      )
    in
    let desktop_service_pkg_keys =
      britton_desktop_host_inventory.instances
      |> std.record.values
      |> std.array.flat_map (fun inst_def =>
        if !(std.record.has_field inst_def.service service_catalog) then
          []
        else
          let mod = std.record.get inst_def.service service_catalog in
          if std.record.has_field "packages" mod.interface then
            mod.interface.packages |> std.array.map pkg_key
          else
            []
      )
    in
    let desktop_unit_packages_covered =
      desktop_service_pkg_keys
      |> std.array.all (fun name => std.record.has_field name lock.packages)
    in
    [
      (std.record.fields lock |> std.array.sort std.string.compare) == ["packages", "schema_version", "system"],
      lock.schema_version == 1,
      lock.system == 'X86_64Linux,
      std.array.length desktop_pkg_index_names > 0,
      std.array.length pkg_entries >= std.array.length desktop_pkg_index_names,
      all_entries_valid,
      index_parity_ok,
      std.array.length desktop_service_pkg_keys > 0,
      desktop_unit_packages_covered,
      lock.packages."noble-fleet-tcb".store_path == "/nix/store/dh6f7g3yl5x7zvnbsdz5f2ax0yzfmlq9-noble-fleet-tcb-npkg-v3-74855007",
      lock.packages.tern.store_path == "/nix/store/82myicdq3ir668garlgx1x31lif0zm4j-tern-1.0.0-x86_64-v2",
      lock.packages.chaoscontrol.store_path == "/nix/store/an3nv6hfnx8hliq4pfnjm4g6iqg9pns7-chaoscontrol-5dfe649a-x86_64",
      # Strict zero-Nix invariant on britton-desktop package index & catalog lock
      !(std.record.has_field "nix" desktop_pkg_index.packages),
      !(std.record.has_field "nix-store" desktop_pkg_index.packages),
      !(std.record.has_field "nix" lock.packages),
      !(std.record.has_field "nix-store" lock.packages),
      # ext4 root + ZFS datapool/nix kernel/user packages pinned to 6.18.60 + kiln-fleet@9a695131
      std.string.contains "linux-6.18.60" lock.packages.kernel.store_path,
      std.string.contains "linux-6.18.60-modules" lock.packages."kernel-modules".store_path,
      std.string.contains "zfs-user-" lock.packages.zfs.store_path,
      std.string.contains "zfs-kernel-" lock.packages."zfs-kernel-modules".store_path,
      std.string.contains "6.18.60" lock.packages."zfs-kernel-modules".store_path,
      lock.packages."kiln-fleet".store_path == "/nix/store/99aplwwhfgf7n17hf7v4p7lpsb3zfbvj-kiln-fleet-27526747-x86_64",
      lock.packages.mantle-bin.store_path == lock.packages.mantle.store_path,
      lock.packages.mantle-bin.blake3 == lock.packages.mantle.blake3,
    ]
    |> std.test.assert_all
  in
  let llm_agents_mantle_recipes_tests =
    let pkg_set = import "packages/llm-agents/default.ncl" in
    let versions = pkg_set.versions in
    let wrappers = pkg_set.wrappers in
    let wf = import "workflows/update-llm-agents.ncl" in
    let expected_pkgs = ["antigravity-cli", "antigravity-hub", "claude-code", "codex", "omp"] in
    let expected_wrappers = [
      "agy-rex-osc7501-setup",
      "agy-second",
      "antigravity-second",
      "claude-rex-osc7501-setup",
      "codex-rex-osc7501-setup",
      "gemini-rex-osc7501-setup",
      "rex-osc7501-hook",
    ]
    in
    let pkg_names = std.record.fields versions.packages |> std.array.sort std.string.compare in
    let all_sri =
      expected_pkgs
      |> std.array.all (fun name =>
        let p = versions.packages."%{name}" in
        (std.string.length p.version > 0)
        && (std.string.is_match "^https://" p.url)
        && (std.string.is_match "^sha(256|512)-" p.hash)
        && (std.string.length p.binary_name > 0)
      )
    in
    let all_wrappers_valid =
      expected_wrappers
      |> std.array.all (fun name =>
        let drv = std.record.get name pkg_set in
        std.record.has_field name wrappers
        && drv.name == name
        && drv.system == 'x86_64-linux
        && drv.sandbox == 'native
        && drv.outputs == ["out"]
        && std.array.length drv.inputs >= 2
      )
    in
    let daily_trigger = std.array.first wf.triggers in
    [
      versions.schema_version == 1,
      pkg_names == expected_pkgs,
      all_sri,
      all_wrappers_valid,
      # agy-second & antigravity-second bind directly to Mantle-built antigravity-cli / antigravity-hub derivations
      (std.array.at 1 pkg_set."agy-second".inputs).name == "antigravity-cli-%{versions.packages."antigravity-cli".version}",
      (std.array.at 1 pkg_set."antigravity-second".inputs).name == "antigravity-hub-%{versions.packages."antigravity-hub".version}",
      # antigravity-hub wraps Electron with GIO/GDK-pixbuf/GSettings + full LD_LIBRARY_PATH
      std.string.contains "GIO_EXTRA_MODULES" (std.array.at 1 pkg_set."antigravity-hub".args),
      std.string.contains "GDK_PIXBUF_MODULE_FILE" (std.array.at 1 pkg_set."antigravity-hub".args),
      std.string.contains "libglvnd" (std.array.at 1 pkg_set."antigravity-hub".args),
      # Closed-loop 15-node Lattice DAG + disabled-by-default daily schedule trigger
      wf.meta.name == "update-llm-agents",
      std.array.length wf.nodes == 15,
      std.array.length wf.edges == 18,
      std.array.length wf.configs == 15,
      std.array.length wf.triggers == 1,
      daily_trigger.id == "daily-llm-agents-check",
      daily_trigger.workflow_name == "update-llm-agents",
      daily_trigger.enabled == false,
      daily_trigger.kind == "schedule",
      daily_trigger.schedule_interval_secs == 86400,
    ]
    |> std.test.assert_all
  in
  let mantle_devshell_fleet_tests =
    let wf = import "workflows/warm-devshells.ncl" in
    let daily_trigger = std.array.first wf.triggers in
    let node_labels = wf.nodes |> std.array.map (fun n => n.label) in
    let default_out = (eval_service "mantle-devshell" 'default "aspen3" "mantle-devshell" {}).host | onix.host.HostOutput in
    let shims_out =
      (
        eval_service
          "mantle-devshell"
          'default
          "aspen3"
          "mantle-devshell"
          {
            enable_compat_shims = true,
            devshell_cache_urls = ["http://192.168.1.252:7780"],
            remote_eval_host = "brittonr@britton-desktop",
          }
      ).host
      | onix.host.HostOutput
    in
    let aspen3_mantle_fleet = (eval_inventory_instance "aspen3" aspen3_host_inventory "mantle-fleet" "host").host | onix.host.HostOutput in
    let aspen3_mantle_devshell = (eval_inventory_instance "aspen3" aspen3_host_inventory "mantle-devshell" "default").host | onix.host.HostOutput in
    let mock_store = fun name => "/nix/store/00000000000000000000000000000000-%{name}" in
    let runtime_stub = {
      runtime = {
        bash = mock_store "bash",
        coreutils = mock_store "coreutils",
        findutils = mock_store "findutils",
        gnugrep = mock_store "gnugrep",
        gnused = mock_store "gnused",
        util_linux = mock_store "util-linux",
        util_linux_mount = mock_store "util-linux-mount",
        util_linux_login = mock_store "util-linux-login",
        kmod = mock_store "kmod",
        systemd = mock_store "systemd",
        switch_to_configuration = mock_store "switch-to-configuration",
        busybox_static = mock_store "busybox-static",
        initrd_fsck = mock_store "initrd-fsck",
        linux_pam = mock_store "linux-pam",
        nftables = mock_store "nftables",
      },
      boot = {
        root_device = "zroot/root",
        root_fs_type = "zfs",
      },
    }
    in
    let aspen3_devshell_fleet_merged = onix.host.merge [runtime_stub, aspen3_mantle_fleet, aspen3_mantle_devshell] in
    [
      # aspen3 inventory wires mantle-devshell cleanly alongside mantle-fleet (zero merge conflicts)
      std.record.has_field "mantle-devshell" aspen3_host_inventory.instances,
      std.record.has_field "mantle/devshell.toml" aspen3_devshell_fleet_merged.files,
      std.record.has_field "direnv/lib/zz-mantle-direnv.sh" aspen3_devshell_fleet_merged.files,
      std.string.contains "mantle-devshell.ncl" aspen3_devshell_fleet_merged.files."direnv/lib/zz-mantle-direnv.sh".text,
      # MEDIUM-2: use_mantle() sources mantle-rust-cache.sh BEFORE _mantle_eval_fast_or_shell so devshell `unset = ["RUSTC_WRAPPER"]` is never clobbered
      (
        let direnv_sh = aspen3_devshell_fleet_merged.files."direnv/lib/zz-mantle-direnv.sh".text in
        let after_eval = std.array.last (std.string.split "_mantle_eval_fast_or_shell \"$mantle_bin\" \"$@\" || return $?" direnv_sh) in
        std.string.contains ". /etc/profile.d/mantle-rust-cache.sh" direnv_sh
        && !(std.string.contains ". /etc/profile.d/mantle-rust-cache.sh" after_eval)
      ),
      aspen3_devshell_fleet_merged.environment.MANTLE_RUST_CACHE_POLICY == "/etc/kiln/mantle-rust-cache-policy.json",
      aspen3_devshell_fleet_merged.environment.KILN_MANTLE_RUST_CACHE_SOCKET == "/run/mantle-rust-cache/daemon.sock",
      aspen3_devshell_fleet_merged.environment.MANTLE_RUST_CACHE_CAS_ENDPOINT == "http://127.0.0.1:7780",
      # Service module default & compat-shim wiring
      std.record.has_field "mantle/devshell.toml" default_out.files,
      std.record.has_field "direnv/lib/zz-mantle-direnv.sh" default_out.files,
      std.record.has_field "profile.d/mantle-devshell.sh" default_out.files,
      std.record.has_field "mantle/rust-cache.env" default_out.files,
      std.record.has_field "mantle/rust-cache-env.nu" default_out.files,
      std.record.has_field "profile.d/mantle-rust-cache.sh" default_out.files,
      std.record.has_field "fish/conf.d/mantle-rust-cache.fish" default_out.files,
      # RUSTC_WRAPPER must NOT be unconditionally forced in host.environment (/etc/pam/environment)
      # while mantle-rustc-wrapper is packaged separately from mantle-bin; only guarded snippets set it.
      !(std.record.has_field "RUSTC_WRAPPER" default_out.environment),
      std.string.contains "export RUSTC_WRAPPER='/run/current-system/sw/bin/mantle-rustc-wrapper'" default_out.files."profile.d/mantle-rust-cache.sh".text,
      std.string.contains "set -gx RUSTC_WRAPPER '/run/current-system/sw/bin/mantle-rustc-wrapper'" default_out.files."fish/conf.d/mantle-rust-cache.fish".text,
      std.string.contains "$env.RUSTC_WRAPPER = $wrapper" default_out.files."mantle/rust-cache-env.nu".text,
      default_out.environment.MANTLE_RUST_CACHE_POLICY == "/etc/kiln/mantle-rust-cache-policy.json",
      default_out.environment.KILN_MANTLE_RUST_CACHE_SOCKET == "/run/mantle-rust-cache/daemon.sock",
      default_out.environment.MANTLE_RUST_CACHE_CAS_ENDPOINT == "http://127.0.0.1:7780",
      # Exact env parity with mantle-fleet so both modules merge with zero conflicts on the same host
      default_out.environment.MANTLE_RUST_CACHE_POLICY == aspen3_mantle_fleet.environment.MANTLE_RUST_CACHE_POLICY,
      default_out.environment.KILN_MANTLE_RUST_CACHE_SOCKET == aspen3_mantle_fleet.environment.KILN_MANTLE_RUST_CACHE_SOCKET,
      !(std.record.has_field "mantle/compat-shims.json" default_out.files),
      !(std.record.has_field "mantle-devshell-setup.service" default_out.units),
      std.record.has_field "mantle/compat-shims.json" shims_out.files,
      std.record.has_field "mantle-devshell-setup.service" shims_out.units,
      shims_out.environment.MANTLE_DEVSHELL_CACHE_URLS == "http://192.168.1.252:7780",
      shims_out.environment.MANTLE_REMOTE_EVAL_HOST == "brittonr@britton-desktop",
      # Typed 14-node Lattice fleet pre-warmer DAG
      wf.meta.name == "warm-devshells",
      std.array.length wf.nodes == 14,
      std.array.length wf.edges == 19,
      std.array.length wf.configs == 14,
      std.array.length wf.triggers == 1,
      std.array.elem "discover-repos" node_labels,
      std.array.elem "warm-repo-lattice" node_labels,
      std.array.elem "warm-repo-mneme" node_labels,
      std.array.elem "warm-repo-compiler-lab" node_labels,
      std.array.elem "warm-repo-systems-lab" node_labels,
      std.array.elem "warm-repo-data-lab" node_labels,
      std.array.elem "warm-repo-rwkv-clm" node_labels,
      std.array.elem "warm-repo-mantle" node_labels,
      std.array.elem "verify-closures" node_labels,
      std.array.elem "report-readiness" node_labels,
      daily_trigger.id == "daily-warm-devshells",
      daily_trigger.workflow_name == "warm-devshells",
      daily_trigger.enabled == false,
      daily_trigger.kind == "schedule",
      daily_trigger.schedule_interval_secs == 86400,
    ]
    |> std.test.assert_all
  in
  let mantle_fleet_mesh_tests =
    let fleet = import "lib/fleet-contracts.ncl" in
    let fleet_hosts = [
      {
        name = "britton-desktop",
        inv = britton_desktop_host_inventory,
        lan_ip = "192.168.1.252",
        iface = "enp13s0",
        mantle_id = "28cf19f99706446aecf018707285beb6c9fa5795638333506ec4193476a72398",
        pkg_index = import "host/britton-desktop-packages.json",
      },
      {
        name = "aspen1",
        inv = aspen1_host_inventory,
        lan_ip = "192.168.1.239",
        iface = "enp191s0",
        mantle_id = "9565dbd2a98edde539542579e270e40ef4d675db065a214d372f267f9cd70cf4",
        pkg_index = import "host/aspen1-packages.json",
      },
      {
        name = "aspen2",
        inv = host_inventory,
        lan_ip = "192.168.1.130",
        iface = "enp191s0",
        mantle_id = "666610da54a2a0872d81ba91dc213a8b1a2e62b3ef4deb924dfbb8d3fce73d17",
        pkg_index = import "host/aspen2-packages.json",
      },
      {
        name = "aspen3",
        inv = aspen3_host_inventory,
        lan_ip = "192.168.1.132",
        iface = "eth0",
        mantle_id = "0841dd9524010c7c6a97e997ae2e7c54f56e19d963a4696343c1ab7dc68caf71",
        pkg_index = import "host/aspen3-packages.json",
      },
      {
        name = "britton-mac-pro",
        inv = britton_mac_pro_host_inventory,
        lan_ip = "192.168.1.52",
        iface = "end0",
        mantle_id = "3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47",
        pkg_index = import "host/britton-mac-pro-packages.json",
      },
    ]
    in
    let expected_peer_pairs =
      fleet_hosts
      |> std.array.map (fun h => { host = h.name, address = h.lan_ip, cache_endpoint = "iroh://%{h.mantle_id}", iroh_port = 7781 })
      |> std.array.sort (fun a b => std.string.compare a.host b.host)
    in
    let expected_trusted_keys =
      fleet_hosts
      |> std.array.map (fun h => { signer_name = h.name, verifier_key_hex = h.mantle_id })
      |> std.array.sort (fun a b => std.string.compare a.signer_name b.signer_name)
    in
    let is_cgnat_cache_url = fun url =>
      std.string.contains "100.100.103.95" url
      || std.string.is_match "^[A-Za-z0-9+.-]+://([^/@]+@)?100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.[0-9]{1,3}\\.[0-9]{1,3}([:/]|$)" url
    in
    let canonical_peers_text =
      ((eval_inventory_instance "britton-desktop" britton_desktop_host_inventory "mantle-fleet" "host").host | onix.host.HostOutput).files."kiln/mantle-cas-peers.json".text
    in
    let canonical_builders_text =
      ((eval_inventory_instance "britton-desktop" britton_desktop_host_inventory "mantle-fleet" "host").host | onix.host.HostOutput).files."kiln/mantle-builders.json".text
    in
    let iroh_fleet_peers =
      (std.deserialize 'Json ((eval_inventory_instance "britton-mac-pro" britton_mac_pro_host_inventory "iroh-fleet" "host").host | onix.host.HostOutput).files."kiln/iroh-fleet.json".text).peers
      |> std.array.map (fun p => { host = p.host, lan_ipv4 = p.lan_ipv4, mantle_endpoint_id = p.mantle_endpoint_id })
      |> std.array.sort (fun a b => std.string.compare a.host b.host)
    in
    let expected_iroh_fleet_peers =
      fleet_hosts
      |> std.array.map (fun h => { host = h.name, lan_ipv4 = h.lan_ip, mantle_endpoint_id = h.mantle_id })
      |> std.array.sort (fun a b => std.string.compare a.host b.host)
    in
    let all_five_hosts_symmetric_mantle_mesh =
      fleet_hosts
      |> std.array.all (fun h =>
        let mf = (eval_inventory_instance h.name h.inv "mantle-fleet" "host").host | onix.host.HostOutput in
        let peers_text = mf.files."kiln/mantle-cas-peers.json".text in
        let builders_text = mf.files."kiln/mantle-builders.json".text in
        let peers_doc = std.deserialize 'Json peers_text in
        let builders_doc = std.deserialize 'Json builders_text in
        let policy_doc = std.deserialize 'Json mf.files."kiln/mantle-rust-cache-policy.json".text in
        let actual_peer_pairs =
          peers_doc.peers
          |> std.array.map (fun p => { host = p.host, address = p.address, cache_endpoint = p.cache_endpoint, iroh_port = p.iroh_port })
          |> std.array.sort (fun a b => std.string.compare a.host b.host)
        in
        let cas_exec = mf.units."mantle-cas-http.service".sections.Service.ExecStart in
        let iface_fw = std.record.get h.iface mf.firewall.interfaces in
        let cache_urls = h.pkg_index.caches |> std.array.map (fun c => c.url) in
        # Inventory is JSON-exportable
        std.is_string (std.serialize 'Json h.inv.instances)
        # Symmetric 5-host direct-LAN mantle-cas-peers.json & mantle-builders.json across all 5 hosts
        && peers_text == canonical_peers_text
        && builders_text == canonical_builders_text
        && actual_peer_pairs == expected_peer_pairs
        && std.array.length builders_doc.builders == 5
        && (peers_doc.peers |> std.array.all (fun p => fleet.is_direct_lan_ipv4 p.address))
        && (builders_doc.builders |> std.array.all (fun b => fleet.is_direct_lan_ipv4 b.address))
        && !(std.string.contains "\"100." peers_text)
        && !(std.string.contains "\"100." builders_text)
        # Exact direct-LAN Iroh bind, loopback HTTP bind, physical LAN UDP :7781 firewall, zero tailscale0
        && std.string.contains "--bind 127.0.0.1:7780 --store /var/lib/kiln-mantle/cas --iroh-bind %{h.lan_ip}:7781" cas_exec
        && !(std.string.contains "100." cas_exec)
        && iface_fw.allowed_tcp_ports == []
        && iface_fw.allowed_udp_ports == [7781]
        && !(std.record.has_field "tailscale0" mf.firewall.interfaces)
        # Shared rust-cache trust policy covers all 5 hosts with exact Ed25519 keys and permits /mantle/store
        && policy_doc.shared_trust_policy.trusted_keys == expected_trusted_keys
        && policy_doc.publication.signer_name == h.name
        && std.array.elem "/mantle/store" policy_doc.readable_roots
        && std.array.elem "/nix/store" policy_doc.readable_roots
        # Host *-packages.json caches: cache.nixos.org + direct-LAN aspen1 (192.168.1.239:5000), ZERO 100.100.103.95 / CGNAT
        && std.array.elem "https://cache.nixos.org" cache_urls
        && std.array.elem "http://192.168.1.239:5000" cache_urls
        && !(cache_urls |> std.array.any is_cgnat_cache_url)
      )
    in
    let all_five_hosts_molten_fabric_and_nickel =
      fleet_hosts
      |> std.array.all (fun h =>
        let fab = (eval_inventory_instance h.name h.inv "molten-fabric" "host").host | onix.host.HostOutput in
        let fab_doc = std.deserialize 'Json fab.files."molten/fabric.json".text in
        let fab_unit = fab.units."molten-fabric.service".sections.Unit in
        let fab_svc = fab.units."molten-fabric.service".sections.Service in
        let fab_fw = std.record.get h.iface fab.firewall.interfaces in
        let tern_out = (eval_inventory_instance h.name h.inv "tern-remote" "host").host | onix.host.HostOutput in
        let tern_unit = tern_out.units."tern-remote.service".sections.Unit in
        let tern_svc = tern_out.units."tern-remote.service".sections.Service in
        let hc = (eval_inventory_instance h.name h.inv "host-common" "host").host | onix.host.HostOutput in
        let tcb_path = "/nix/store/00000000000000000000000000000000-noble-fleet-tcb" in
        let nickel_path = "/nix/store/00000000000000000000000000000000-nickel" in
        let kiln_fleet_path = "/nix/store/00000000000000000000000000000000-kiln-fleet" in
        let tern_path = "/nix/store/00000000000000000000000000000000-tern" in
        let pinned_tcb_manifest_blake3 = "611e7831d72e8be615d37b921f78b26283e150e416b40ed6dd673e5028e7fe69" in
        let conv_settings = h.inv.instances."onixos-converged".roles.host.settings in
        # Audit H2 & L2-C1/C3: molten-fabric wired on all 5 hosts with direct-LAN bind, TCB CA & manifest BLAKE3 pin,
        # 6 Aspen/Rising-Tide ports, activation-safe timeouts/burst bounds, and LAN-scoped UDP :9444
        std.record.has_field "molten-fabric" h.inv.instances
        && std.record.has_field "noble-fleet-tcb" h.pkg_index.packages
        && std.array.elem tcb_path fab.packages
        && fab.files."onixos/fleet-tcb-ca-path".text == "%{tcb_path}\n"
        && fab.files."onixos/fleet-tcb-manifest-blake3".mode == "0644"
        && fab.files."onixos/fleet-tcb-manifest-blake3".text == "%{pinned_tcb_manifest_blake3}\n"
        && fab.environment.ONIX_FLEET_TCB_MANIFEST_BLAKE3 == pinned_tcb_manifest_blake3
        && std.array.elem "ONIX_FLEET_TCB_MANIFEST_BLAKE3=%{pinned_tcb_manifest_blake3}" fab_svc.Environment
        && fab_svc.TimeoutStartSec == "25s"
        && fab_unit.StartLimitBurst == "5"
        && fab_unit.StartLimitIntervalSec == "60s"
        && fab_doc.schema == "molten.fabric.config.v1"
        && fab_doc.host == h.name
        && fab_doc.live_bind == "%{h.lan_ip}:9444"
        && fab_doc.hardware_quorum.enabled == true
        && fab_doc.hardware_quorum.threshold == 2
        && std.array.elem "onix.rising-tide.receipts.v1" fab_doc.admitted_ports
        && std.array.elem "onix.rising-tide.schedules.v1" fab_doc.admitted_ports
        && fab_doc.fleet_tcb.ca_store_path == tcb_path
        && fab_doc.fleet_tcb.manifest_blake3 == pinned_tcb_manifest_blake3
        && fab_fw.allowed_udp_ports == [9444]
        && !(std.record.has_field "tailscale0" fab.firewall.interfaces)
        # Tern 1.0.0 remote session daemon wired on all 5 fleet hosts (UDP :8376) with bounded start timeout/burst
        && std.record.has_field "tern-remote" h.inv.instances
        && std.record.has_field "tern" h.pkg_index.packages
        && std.array.elem tern_path tern_out.packages
        && std.record.has_field "tern-remote.service" tern_out.units
        && tern_svc.TimeoutStartSec == "25s"
        && tern_unit.StartLimitBurst == "5"
        && tern_unit.StartLimitIntervalSec == "60s"
        && tern_out.firewall.allowed_udp_ports == [8376]
        # Audit H3 & L2-H3: host-common retains nickel & kiln-fleet in every host closure so /run/current-system/sw/bin/kiln-fleet is always present
        && std.record.has_field "nickel" h.pkg_index.packages
        && std.array.elem nickel_path hc.packages
        && std.record.has_field "kiln-fleet" h.pkg_index.packages
        && std.array.elem kiln_fleet_path hc.packages
        # L2-H3: Zero hardcoded raw /nix/store/ kiln_bin overrides on onixos-converged across all 5 hosts
        && !(std.record.has_field "kiln_bin" conv_settings)
      )
    in
    let aspen2_molten_fab = (eval_inventory_instance "aspen2" host_inventory "molten-fabric" "host").host | onix.host.HostOutput in
    let macpro_molten_fab = (eval_inventory_instance "britton-mac-pro" britton_mac_pro_host_inventory "molten-fabric" "host").host | onix.host.HostOutput in
    let aspen2_pubkeys_doc = std.deserialize 'Json aspen2_molten_fab.files."molten/trusted-source-gate-pubkeys.json".text in
    let macpro_pubkeys_doc = std.deserialize 'Json macpro_molten_fab.files."molten/trusted-source-gate-pubkeys.json".text in
    let mock_store = fun name => "/nix/store/00000000000000000000000000000000-%{name}" in
    let aspen1_runtime_stub = {
      runtime = {
        bash = mock_store "bash",
        coreutils = mock_store "coreutils",
        findutils = mock_store "findutils",
        gnugrep = mock_store "gnugrep",
        gnused = mock_store "gnused",
        util_linux = mock_store "util-linux",
        util_linux_mount = mock_store "util-linux-mount",
        util_linux_login = mock_store "util-linux-login",
        kmod = mock_store "kmod",
        systemd = mock_store "systemd",
        switch_to_configuration = mock_store "switch-to-configuration",
        busybox_static = mock_store "busybox-static",
        initrd_fsck = mock_store "initrd-fsck",
        linux_pam = mock_store "linux-pam",
        nftables = mock_store "nftables",
      },
      boot = {
        root_device = "/dev/disk/by-partlabel/disk-main-aspen1-root",
        root_fs_type = "ext4",
      },
    }
    in
    let aspen1_molten_merge =
      onix.host.merge [
        aspen1_runtime_stub,
        (eval_inventory_instance "aspen1" aspen1_host_inventory "host-common" "host").host,
        (eval_inventory_instance "aspen1" aspen1_host_inventory "molten-node" "host").host,
        (eval_inventory_instance "aspen1" aspen1_host_inventory "molten-fabric" "host").host,
      ]
    in
    [
      all_five_hosts_symmetric_mantle_mesh,
      all_five_hosts_molten_fabric_and_nickel,
      # L2-C1: Declarative trusted-source-gate-pubkeys.json (mode 0644) pinned on aspen2 & britton-mac-pro
      aspen2_molten_fab.files."molten/trusted-source-gate-pubkeys.json".mode == "0644",
      aspen2_pubkeys_doc.schema == "molten-trusted-source-gate-pubkeys-v1",
      aspen2_pubkeys_doc.ed25519_public_keys == ["cdd2549a01e9a435a9758e4313a77cab8014a8ec53f94f8ab6ab97e0a7f3e68f"],
      std.array.elem "/etc/molten/trusted-source-gate-pubkeys.json" aspen2_molten_fab.units."molten-fabric.service".sections.Service.ReadOnlyPaths,
      macpro_molten_fab.files."molten/trusted-source-gate-pubkeys.json".mode == "0644",
      macpro_pubkeys_doc.schema == "molten-trusted-source-gate-pubkeys-v1",
      macpro_pubkeys_doc.ed25519_public_keys == ["0c62654d0395ca3c1a376be9c0f2af182381d4b3c9e95b3eaed4ba5964f70f7e"],
      std.array.elem "/etc/molten/trusted-source-gate-pubkeys.json" macpro_molten_fab.units."molten-fabric.service".sections.Service.ReadOnlyPaths,
      std.record.has_field "molten" aspen1_molten_merge.users,
      std.record.has_field "molten-fabric" aspen1_molten_merge.users,
      std.record.has_field "molten-node.service" aspen1_molten_merge.units,
      std.record.has_field "molten-fabric.service" aspen1_molten_merge.units,
      iroh_fleet_peers == expected_iroh_fleet_peers,
    ]
    |> std.test.assert_all
  in
  let ha_fleet_wiring_tests =
    let hosts = [
      { name = "aspen1", inv = aspen1_host_inventory },
      { name = "aspen2", inv = host_inventory },
      { name = "aspen3", inv = aspen3_host_inventory },
      { name = "britton-desktop", inv = britton_desktop_host_inventory },
    ]
    in
    let all_have_reliability_stack =
      hosts
      |> std.array.all (fun h =>
        let gc = (eval_inventory_instance h.name h.inv "onixos-gc" "host").host | onix.host.HostOutput in
        let bless = (eval_inventory_instance h.name h.inv "onixos-boot-bless" "host").host | onix.host.HostOutput in
        let conv = (eval_inventory_instance h.name h.inv "onixos-converged" "host").host | onix.host.HostOutput in
        let rescue = (eval_inventory_instance h.name h.inv "onixos-rescue-iroh" "host").host | onix.host.HostOutput in
        let wd = bless.files."systemd/system.conf.d/90-onixos-watchdog.conf".text in
        let conv_pol = std.deserialize 'Json conv.files."onix/converged-policy.json".text in
        let rescue_pol = std.deserialize 'Json rescue.files."onix/rescue-iroh-policy.json".text in
        gc.files."systemd/system/nix-gc.timer".link == "/dev/null"
        && gc.files."systemd/system/nix-gc.service".link == "/dev/null"
        && std.record.has_field "onixos-gc.timer" gc.units
        && std.record.has_field "onixos-disk-guard.timer" gc.units
        && std.record.has_field "onixos-boot-bless.service" bless.units
        && std.string.contains "RuntimeWatchdogSec=60s" wd
        && std.string.contains "RebootWatchdogSec=2min" wd
        && std.string.contains "KExecWatchdogSec=2min" wd
        && conv_pol.schema == "onix.converged-policy.v1"
        && conv_pol.enabled == (h.name == "aspen2")
        && conv_pol.mode == "observe_only"
        && conv_pol.unauthenticated_http_forbidden == true
        && rescue_pol.schema == "onix.rescue-iroh-policy.v1"
        && rescue_pol.enabled == true
        && std.record.has_field "onixos-rescue-sync.service" rescue.units
        && std.record.has_field "onixos-rescue-iroh.service" rescue.units
        && rescue.units."onixos-rescue-iroh.service".sections.Unit.ConditionFileIsExecutable == "/var/lib/onixos-rescue/bin/onixos-rescue"
        && rescue.units."onixos-rescue-iroh.service".sections.Unit.PartOf == ["onixos-rescue-sync.service"]
        && (rescue.units."onixos-rescue-sync.service".sections.Service.Environment |> std.array.any (fun e => std.string.contains "ONIXOS_RESCUE_SOURCE_BIN=" e))
        && rescue_pol.unauthenticated_http_forbidden == true
      )
    in
    let aspen1_swarm_toml =
      ((eval_inventory_instance "aspen1" aspen1_host_inventory "swarm-news" "host").host | onix.host.HostOutput).files."swarm-news/renews.toml".text
    in
    let aspen1_renews_toml =
      ((eval_inventory_instance "aspen1" aspen1_host_inventory "renews-iroh" "host").host | onix.host.HostOutput).files."renews-iroh/renews.toml".text
    in
    [
      all_have_reliability_stack,
      std.string.contains "bootstrap_peers = [" aspen1_swarm_toml,
      std.string.contains "bootstrap_peers = [" aspen1_renews_toml,
      std.string.contains "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa" aspen1_swarm_toml,
      std.string.contains "0ce1b3d2b06fc83fc41107d536bf810a323f1aa6d829910a6ef0f86fc36d4e7b" aspen1_swarm_toml,
      std.string.contains "b4350ab53a20549ef67c715eb1ba1d92723ee43dea17d39e64b86737bfa4ee25" aspen1_swarm_toml,
    ]
    |> std.test.assert_all
  in
  let fleet_rising_tide_dag_tests =
    let dag_schema = import "dag/dag-schema.ncl" in
    let dag = import "dag/fleet-rising-tide.ncl" in
    let node_ids = dag.nodes |> std.array.map (fun n => n.id) in
    let rust_nodes = dag.nodes |> std.array.filter (fun n => n.stage == "rust-binaries") in
    let gen_nodes = dag.nodes |> std.array.filter (fun n => n.stage == "host-generations") in
    let verify_nodes = dag.nodes |> std.array.filter (fun n => n.stage == "verification") in
    let tcb_node = std.array.first (dag.nodes |> std.array.filter (fun n => n.id == "noble-fleet-tcb")) in
    let verify_tcb_x86 = std.array.first (dag.nodes |> std.array.filter (fun n => n.id == "verify-tcb-x86_64")) in
    let verify_tcb_arm = std.array.first (dag.nodes |> std.array.filter (fun n => n.id == "verify-tcb-aarch64")) in
    let verify_closure_node = std.array.first (dag.nodes |> std.array.filter (fun n => n.id == "verify-closure")) in
    let repeatability_node = std.array.first (dag.nodes |> std.array.filter (fun n => n.id == "repeatability-gate")) in
    let promote_node = std.array.first (dag.nodes |> std.array.filter (fun n => n.id == "promote-check")) in
    let mantle_build_nodes = dag.nodes |> std.array.filter (fun n => std.array.at 0 n.command == "mantle") in
    let aarch64_nodes = dag.nodes |> std.array.filter (fun n => n.system == "aarch64-linux") in
    let base_node = std.array.first dag.nodes in
    [
      # Positive: fleet-rising-tide DAG schema, JSON-exportability, 22-node topology, early-cutoff keys
      std.is_string (std.serialize 'Json dag),
      onix.testing.assert_ok (dag_schema.validate_dag dag),
      dag.schema == "mantle.dag.v1",
      dag.name == "fleet-rising-tide",
      dag.transport == "iroh-only",
      dag.action_result_schema == "mantle-action-result-v1",
      dag.state_dir == "/var/lib/kiln-mantle/state",
      std.array.length dag.nodes == 22,
      tcb_node.language == "lean",
      tcb_node.system == "dual-isa",
      tcb_node.early_cutoff.strategy == "abi-manifest-blake3",
      std.array.length rust_nodes == 10,
      std.array.length gen_nodes == 5,
      std.array.elem "guest-chaoscontrol" node_ids,
      std.array.length verify_nodes == 5,
      std.array.elem "verify-tcb-x86_64" node_ids,
      std.array.elem "verify-tcb-aarch64" node_ids,
      std.array.elem "verify-closure" node_ids,
      std.array.elem "repeatability-gate" node_ids,
      std.array.elem "promote-check" node_ids,
      std.array.elem "gen-aspen1" node_ids,
      std.array.elem "gen-aspen2" node_ids,
      std.array.elem "gen-aspen3" node_ids,
      std.array.elem "gen-britton-desktop" node_ids,
      std.array.elem "gen-britton-mac-pro" node_ids,
      # L2-H4: real OnixOS @ 359d8c70 CLI flags (no --cas-peers, real --lib/--services/--catalog, real verify-tcb & verify-closure, zero relative packages/*.ncl)
      gen_nodes
      |> std.array.all (fun n =>
        !(std.array.elem "--cas-peers" n.command)
        && std.array.elem "--lib" n.command
        && std.array.elem "--services" n.command
        && std.array.elem "--catalog" n.command
      ),
      std.array.at 0 verify_tcb_x86.command == "onix",
      std.array.at 1 verify_tcb_x86.command == "verify-tcb",
      std.array.elem "--ca-dir" verify_tcb_x86.command,
      std.array.elem "--expected-manifest-blake3" verify_tcb_x86.command,
      std.array.elem "--exec-smoke" verify_tcb_x86.command,
      std.array.elem "--json" verify_tcb_x86.command,
      std.array.at 0 verify_tcb_arm.command == "onix",
      std.array.at 1 verify_tcb_arm.command == "verify-tcb",
      verify_tcb_arm.builder_route == "aarch64-linux",
      std.array.elem "--expected-manifest-blake3" verify_tcb_arm.command,
      std.array.elem "--exec-smoke" verify_tcb_arm.command,
      std.array.at 0 verify_closure_node.command == "onix",
      std.array.at 1 verify_closure_node.command == "verify-closure",
      std.array.elem "--json" verify_closure_node.command,
      !(std.array.elem "mantle" verify_closure_node.command),
      # Empirically verified mantle build + molten rising-tide emit/promote-check CLI flags
      mantle_build_nodes
      |> std.array.all (fun n =>
        !(std.array.elem "--builder-pool" n.command)
        && std.array.elem "--p2p-offload" n.command
      ),
      std.array.at 0 repeatability_node.command == "molten",
      std.array.at 1 repeatability_node.command == "rising-tide",
      std.array.at 2 repeatability_node.command == "emit",
      std.array.elem "--repo" repeatability_node.command,
      std.array.elem "--git-rev" repeatability_node.command,
      std.array.elem "--host" repeatability_node.command,
      std.array.elem "--arch" repeatability_node.command,
      std.array.elem "--generation-blake3" repeatability_node.command,
      std.array.elem "--provenance" repeatability_node.command,
      std.array.elem "--status" repeatability_node.command,
      std.array.elem "--non-claim" repeatability_node.command,
      !(std.array.elem "--kind" repeatability_node.command),
      !(std.array.elem "--candidate-gen" repeatability_node.command),
      std.array.at 0 promote_node.command == "molten",
      std.array.at 1 promote_node.command == "rising-tide",
      std.array.at 2 promote_node.command == "promote-check",
      std.array.elem "611e7831d72e8be615d37b921f78b26283e150e416b40ed6dd673e5028e7fe69" promote_node.command,
      std.array.elem "fresh_physical_host" promote_node.command,
      std.array.elem "deterministic_chaos_control_vm" promote_node.command,
      !(std.array.elem "verify-tcb-x86_64" promote_node.command),
      !(std.array.elem "fleet-rising-tide" promote_node.command),
      dag.nodes
      |> std.array.all (fun n =>
        !(n.command |> std.array.any (fun tok => std.string.is_match "^packages/" tok))
      ),
      aarch64_nodes |> std.array.all (fun n => n.builder_route == "aarch64-linux"),
      dag.nodes |> std.array.all (fun n => n.early_cutoff.output_digest_kind == "blake3" && std.array.length n.early_cutoff.key_inputs >= 2),

      # Negative: fail-closed contract checks against invalid DAG specs
      onix.testing.assert_error_contains
        (dag_schema.validate_dag (dag & { transport | force = "ssh" }))
        "iroh-only",
      onix.testing.assert_error_contains
        (dag_schema.validate_dag (dag & { state_dir | force = "/nix/store/bad-state" }))
        "outside /nix/store",
      onix.testing.assert_error_contains
        (dag_schema.validate_dag (dag & { nodes | force = [base_node & { deps | force = ["noble-fleet-tcb"] }] }))
        "cyclic",
      onix.testing.assert_error_contains
        (dag_schema.validate_dag (dag & { nodes | force = [base_node & { deps | force = ["nonexistent-node"] }] }))
        "unknown",
      onix.testing.assert_error_contains
        (dag_schema.validate_dag (dag & { nodes | force = [base_node, base_node] }))
        "unique",
      onix.testing.assert_error_contains
        (dag_schema.validate_dag (dag & { nodes | force = [base_node & { command | force = ["nix-store", "--realise"] }] }))
        "nix-store",
      onix.testing.assert_error_contains
        (dag_schema.validate_dag (dag & { nodes | force = [base_node & { command | force = ["mantle", "--peer", "100.82.25.30"] }] }))
        "CGNAT",
      onix.testing.assert_error_contains
        (dag_schema.validate_dag (dag & { nodes | force = [base_node & { command | force = ["mantle", "--bind", "0.0.0.0:7780"] }] }))
        "0.0.0.0",
      onix.testing.assert_error_contains
        (dag_schema.validate_dag (dag & { cas_peers_file | force = "relative/peers.json" }))
        "cas_peers_file",
      onix.testing.assert_error_contains
        (dag_schema.validate_dag (dag & { nodes | force = [base_node & { outputs | force = ["../escape.json"] }] }))
        "outputs",
      onix.testing.assert_error_contains
        (dag_schema.validate_dag (dag & { nodes | force = [base_node & { state_dir | force = "/nix/store/bad" }] }))
        "state_dir",
      onix.testing.assert_error_contains
        (dag_schema.validate_dag (dag & { nodes | force = [base_node & { early_cutoff | force = { strategy = "abi-manifest-blake3", key_inputs = [], output_digest_kind = "blake3" } }] }))
        "early_cutoff",
    ]
    |> std.test.assert_all
  in
  let mantle_active_fleet_wiring_tests =
    let five_hosts = [
      { name = "aspen1", inv = aspen1_host_inventory },
      { name = "aspen2", inv = host_inventory },
      { name = "aspen3", inv = aspen3_host_inventory },
      { name = "britton-desktop", inv = britton_desktop_host_inventory },
      { name = "britton-mac-pro", inv = britton_mac_pro_host_inventory },
    ]
    in
    let all_five_hosts_active_mantle =
      five_hosts
      |> std.array.all (fun h =>
        let mf = (eval_inventory_instance h.name h.inv "mantle-fleet" "host").host | onix.host.HostOutput in
        let md = (eval_inventory_instance h.name h.inv "mantle-daemon" "host").host | onix.host.HostOutput in
        let gc = (eval_inventory_instance h.name h.inv "onixos-gc" "host").host | onix.host.HostOutput in
        let conv = (eval_inventory_instance h.name h.inv "onixos-converged" "host").host | onix.host.HostOutput in
        let trust_doc = std.deserialize 'Json mf.files."kiln/mantle-action-result-trust.json".text in
        let remote_doc = std.deserialize 'Json mf.files."kiln/mantle-remote-builders.json".text in
        let gc_pol = std.deserialize 'Json gc.files."onix/gc-policy.json".text in
        let conv_pol = std.deserialize 'Json conv.files."onix/converged-policy.json".text in
        # Unified Mantle state dir, CAS peers, fail-open symlink-expanding RUSTC_WRAPPER, trust & remote builders
        mf.environment.ONIX_MANTLE_STATE_DIR == "/var/lib/kiln-mantle/state"
        && mf.environment.KILN_MANTLE_STATE == "/var/lib/kiln-mantle/state"
        && mf.environment.MANTLE_CAS_PEERS == "/etc/kiln/mantle-cas-peers.json"
        && mf.environment.RUSTC_WRAPPER == "/etc/kiln/mantle-rustc-wrapper.nu"
        && std.string.contains "with-env { MANTLE_RUST_CACHE_POLICY: $policy_real }" mf.files."kiln/mantle-rustc-wrapper.nu".text
        && trust_doc.schema == "mantle-action-result-v1"
        && std.array.length trust_doc.trusted_producers == 5
        && remote_doc.schema == "kiln.mantle-remote-builders.v1"
        && remote_doc.routes."x86_64-linux" == ["britton-desktop", "aspen2", "aspen1", "aspen3"]
        && remote_doc.routes."aarch64-linux" == ["britton-mac-pro"]
        # mantle-daemon wired with StateDirectory, `mantle serve daemon`, and opt-in omnibin disabled by default
        && std.record.has_field "mantle-daemon" h.inv.instances
        && md.units."mantle-daemon.service".sections.Service.StateDirectory == "mantle-daemon"
        && std.string.contains "serve daemon --socket $socket_path" md.files."kiln/mantle-daemon-launch.nu".text
        && !(std.record.has_field "mantle-omnibin.service" md.units)
        && md.environment.ONIX_MANTLE_STATE_DIR == "/var/lib/kiln-mantle/state"
        # onixos-gc wired with Aspen lease-gated `molten mantle-coord gc-plan-check --claim` & RW coordinator state root
        && gc_pol.mantle_gc_enable == true
        && gc_pol.aspen_lease_gate_enable == true
        && gc_pol.aspen_coord_state_root == "/var/lib/molten-fabric"
        && std.array.elem "-/var/lib/molten-fabric" gc.units."onixos-gc.service".sections.Service.ReadWritePaths
        && std.string.contains "mantle-coord gc-plan-check --state-root $aspen_state_root --host %{h.name} --plan-digest $plan_id --store-dir $mantle_store_dir --now-ms $now_ms --claim --json ...$evict_args" gc.files."onix/bin/onixos-mantle-gc.nu".text
        # onixos-converged honors unified state dir & FastCDC delta peer sync
        && conv_pol.mantle_state_dir == "/var/lib/kiln-mantle/state"
        && conv_pol.delta_peer_sync == true
        && conv_pol.force_no_delta_peer == false
      )
    in
    let mock_store = fun name => "/nix/store/00000000000000000000000000000000-%{name}" in
    let runtime_stub = {
      runtime = {
        bash = mock_store "bash",
        coreutils = mock_store "coreutils",
        findutils = mock_store "findutils",
        gnugrep = mock_store "gnugrep",
        gnused = mock_store "gnused",
        util_linux = mock_store "util-linux",
        util_linux_mount = mock_store "util-linux-mount",
        util_linux_login = mock_store "util-linux-login",
        kmod = mock_store "kmod",
        systemd = mock_store "systemd",
        switch_to_configuration = mock_store "switch-to-configuration",
        busybox_static = mock_store "busybox-static",
        initrd_fsck = mock_store "initrd-fsck",
        linux_pam = mock_store "linux-pam",
        nftables = mock_store "nftables",
      },
      boot = {
        root_device = "/dev/disk/by-partlabel/disk-main-aspen2-root",
        root_fs_type = "ext4",
      },
    }
    in
    # Prove zero env/file/unit merge conflicts when combining all Mantle modules on aspen2
    let aspen2_mantle_merge =
      onix.host.merge [
        runtime_stub,
        (eval_inventory_instance "aspen2" host_inventory "mantle-fleet" "host").host,
        (eval_inventory_instance "aspen2" host_inventory "mantle-daemon" "host").host,
        (eval_inventory_instance "aspen2" host_inventory "onixos-builder" "host").host,
        (eval_inventory_instance "aspen2" host_inventory "swarm-worker-toolchain" "host").host,
        (eval_inventory_instance "aspen2" host_inventory "onixos-gc" "host").host,
        (eval_inventory_instance "aspen2" host_inventory "onixos-converged" "host").host,
      ]
    in
    [
      all_five_hosts_active_mantle,
      aspen2_mantle_merge.environment.ONIX_MANTLE_STATE_DIR == "/var/lib/kiln-mantle/state",
      aspen2_mantle_merge.environment.KILN_MANTLE_STATE == "/var/lib/kiln-mantle/state",
      aspen2_mantle_merge.environment.MANTLE_CAS_PEERS == "/etc/kiln/mantle-cas-peers.json",
      aspen2_mantle_merge.environment.RUSTC_WRAPPER == "/etc/kiln/mantle-rustc-wrapper.nu",
      std.record.has_field "mantle-rust-cache.service" aspen2_mantle_merge.units,
      std.record.has_field "mantle-cas-http.service" aspen2_mantle_merge.units,
      std.record.has_field "mantle-daemon.service" aspen2_mantle_merge.units,
      std.record.has_field "onixos-gc.service" aspen2_mantle_merge.units,
      std.record.has_field "onixos-converged.service" aspen2_mantle_merge.units,
    ]
    |> std.test.assert_all
  in
  # L2-H2: Assert onixos-boot-bless.grub_dir == "<esp>/" ++ host-base.boot_loader.grub_dir across all 5 hosts
  let boot_bless_grub_dir_parity_tests =
    let five_hosts = [
      { name = "aspen1", inv = aspen1_host_inventory, expected = "/boot/grub" },
      { name = "aspen2", inv = host_inventory, expected = "/boot/grub" },
      { name = "aspen3", inv = aspen3_host_inventory, expected = "/boot/grub" },
      { name = "britton-desktop", inv = britton_desktop_host_inventory, expected = "/boot/grub" },
      { name = "britton-mac-pro", inv = britton_mac_pro_host_inventory, expected = "/boot/EFI/BOOT" },
    ]
    in
    let all_five_hosts_match =
      five_hosts
      |> std.array.all (fun h =>
        let bl = h.inv.instances."host-base".roles.host.settings.boot_loader in
        let esp = if std.record.has_field "esp" bl then bl.esp else "/boot" in
        let base_grub_dir = if std.record.has_field "grub_dir" bl then bl.grub_dir else "grub" in
        let derived_grub_dir = "%{esp}/%{base_grub_dir}" in
        let bless = (eval_inventory_instance h.name h.inv "onixos-boot-bless" "host").host | onix.host.HostOutput in
        let bless_pol = std.deserialize 'Json bless.files."onix/boot-bless-policy.json".text in
        derived_grub_dir == h.expected
        && bless_pol.grub_dir == derived_grub_dir
      )
    in
    [
      all_five_hosts_match,
      britton_mac_pro_host_inventory.instances."host-base".roles.host.settings.boot_loader.grub_dir == "EFI/BOOT",
      britton_mac_pro_host_inventory.instances."onixos-boot-bless".roles.host.settings.grub_dir == "/boot/EFI/BOOT",
    ]
    |> std.test.assert_all
  in
  # L2-C3: Assert bounded TimeoutStartSec + StartLimitBurst + StartLimitIntervalSec on all fleet services & ONIX_FLEET_TCB_MANIFEST_BLAKE3 on onixos-gc
  let activation_safe_timeout_and_burst_tests =
    let pinned_tcb_manifest_blake3 = "611e7831d72e8be615d37b921f78b26283e150e416b40ed6dd673e5028e7fe69" in
    let five_hosts = [
      { name = "aspen1", inv = aspen1_host_inventory },
      { name = "aspen2", inv = host_inventory },
      { name = "aspen3", inv = aspen3_host_inventory },
      { name = "britton-desktop", inv = britton_desktop_host_inventory },
      { name = "britton-mac-pro", inv = britton_mac_pro_host_inventory },
    ]
    in
    let all_five_hosts_bounded =
      five_hosts
      |> std.array.all (fun h =>
        let fab = (eval_inventory_instance h.name h.inv "molten-fabric" "host").host | onix.host.HostOutput in
        let gc = (eval_inventory_instance h.name h.inv "onixos-gc" "host").host | onix.host.HostOutput in
        let conv = (eval_inventory_instance h.name h.inv "onixos-converged" "host").host | onix.host.HostOutput in
        let rescue = (eval_inventory_instance h.name h.inv "onixos-rescue-iroh" "host").host | onix.host.HostOutput in
        let md = (eval_inventory_instance h.name h.inv "mantle-daemon" "host").host | onix.host.HostOutput in
        let tern = (eval_inventory_instance h.name h.inv "tern-remote" "host").host | onix.host.HostOutput in
        let conv_ok =
          if std.record.has_field "onixos-converged.service" conv.units then
            conv.units."onixos-converged.service".sections.Service.TimeoutStartSec == "25s"
            && conv.units."onixos-converged.service".sections.Unit.StartLimitBurst == "5"
            && conv.units."onixos-converged.service".sections.Unit.StartLimitIntervalSec == "60s"
          else
            true
        in
        fab.units."molten-fabric.service".sections.Service.TimeoutStartSec == "25s"
        && fab.units."molten-fabric.service".sections.Unit.StartLimitBurst == "5"
        && fab.units."molten-fabric.service".sections.Unit.StartLimitIntervalSec == "60s"
        && std.array.elem "ONIX_FLEET_TCB_MANIFEST_BLAKE3=%{pinned_tcb_manifest_blake3}" gc.units."onixos-gc.service".sections.Service.Environment
        && std.array.elem "ONIX_FLEET_TCB_MANIFEST_BLAKE3=%{pinned_tcb_manifest_blake3}" gc.units."onixos-disk-guard.service".sections.Service.Environment
        && conv_ok
        && rescue.units."onixos-rescue-iroh.service".sections.Service.TimeoutStartSec == "25s"
        && rescue.units."onixos-rescue-iroh.service".sections.Unit.StartLimitBurst == "5"
        && rescue.units."onixos-rescue-iroh.service".sections.Unit.StartLimitIntervalSec == "60s"
        && md.units."mantle-daemon.service".sections.Service.TimeoutStartSec == "25s"
        && md.units."mantle-daemon.service".sections.Unit.StartLimitBurst == "5"
        && md.units."mantle-daemon.service".sections.Unit.StartLimitIntervalSec == "60s"
        && tern.units."tern-remote.service".sections.Service.TimeoutStartSec == "25s"
        && tern.units."tern-remote.service".sections.Unit.StartLimitBurst == "5"
        && tern.units."tern-remote.service".sections.Unit.StartLimitIntervalSec == "60s"
      )
    in
    [
      all_five_hosts_bounded,
    ]
    |> std.test.assert_all
  in
  # L4-H2: Shift-left odd-parity Raft voter topology contract (3 or 5 distinct voters; even 2/4/6 & duplicates fail closed)
  let raft_voter_topology_contract_tests =
    let fleet_contracts = import "lib/fleet-contracts.ncl" in
    let raft_topology = import "lib/raft-topology.ncl" in
    let default_3 = fleet_contracts.default_cluster_nodes in
    let five_node =
      fleet_contracts.known_fleet_voters
      & {
        britton-mac-pro = {
          lan_ipv4 = "192.168.1.52",
          endpoint_id = "9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846",
          raft_port = 9420,
          iroh_rpc_port = 9421,
          api_port = 8095,
        },
      }
    in
    let two_node = {
      britton-desktop = default_3.britton-desktop,
      aspen1 = default_3.aspen1,
    }
    in
    let four_node = fleet_contracts.known_fleet_voters in
    let six_node =
      five_node
      & {
        aspen4 = {
          lan_ipv4 = "192.168.1.134",
          endpoint_id = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
          raft_port = 9420,
          iroh_rpc_port = 9421,
          api_port = 8095,
        },
      }
    in
    let dup_eid =
      default_3
      & {
        aspen3 = default_3.aspen3 & { endpoint_id | force = default_3.aspen1.endpoint_id },
      }
    in
    let dup_ip =
      default_3
      & {
        aspen3 = default_3.aspen3 & { lan_ipv4 | force = default_3.aspen1.lan_ipv4 },
      }
    in
    let checked_3 = default_3 | raft_topology.OddParityVoterTopology onix in
    let checked_5 = five_node | raft_topology.OddParityVoterTopology onix in
    let checked_list_3 = ["britton-desktop", "aspen1", "aspen3"] | raft_topology.OddParityVoterIdList in
    # Live cluster instances across britton-desktop, aspen1, aspen3 enforce 3-voter odd-parity agreement
    let desktop_voters =
      let s = britton_desktop_host_inventory.instances."kiln-fleet-coordinator".roles.host.settings in
      if std.record.has_field "cluster_nodes" s then s.cluster_nodes else default_3
    in
    let aspen1_voters =
      let s = aspen1_host_inventory.instances."kiln-fleet-cluster".roles.host.settings in
      if std.record.has_field "cluster_nodes" s then s.cluster_nodes else default_3
    in
    let aspen3_voters =
      let s = aspen3_host_inventory.instances."kiln-fleet-cluster".roles.host.settings in
      if std.record.has_field "cluster_nodes" s then s.cluster_nodes else default_3
    in
    [
      std.array.length (std.record.fields checked_3) == 3,
      std.array.length (std.record.fields checked_5) == 5,
      std.array.length checked_list_3 == 3,
      onix.testing.assert_ok (raft_topology.validate_raft_voter_topology desktop_voters),
      onix.testing.assert_ok (raft_topology.validate_raft_voter_topology aspen1_voters),
      onix.testing.assert_ok (raft_topology.validate_raft_voter_topology aspen3_voters),
      (std.record.fields desktop_voters |> std.array.sort std.string.compare)
      == (std.record.fields aspen1_voters |> std.array.sort std.string.compare),
      (std.record.fields aspen1_voters |> std.array.sort std.string.compare)
      == (std.record.fields aspen3_voters |> std.array.sort std.string.compare),
      # Negative: even-node quorum traps (2, 4, 6), degenerate (1), and duplicate IDs/IPs fail closed
      onix.testing.assert_error_contains
        (raft_topology.validate_raft_voter_topology { britton-desktop = default_3.britton-desktop })
        "odd number >= 3 (3 or 5)",
      onix.testing.assert_error_contains
        (raft_topology.validate_raft_voter_topology two_node)
        "odd number >= 3 (3 or 5)",
      onix.testing.assert_error_contains
        (raft_topology.validate_raft_voter_topology four_node)
        "odd number >= 3 (3 or 5)",
      onix.testing.assert_error_contains
        (raft_topology.validate_raft_voter_topology six_node)
        "odd number >= 3 (3 or 5)",
      onix.testing.assert_error_contains
        (raft_topology.validate_raft_voter_topology dup_eid)
        "endpoint_id values must be distinct",
      onix.testing.assert_error_contains
        (raft_topology.validate_raft_voter_topology dup_ip)
        "lan_ipv4 addresses must be distinct",
      onix.testing.assert_error_contains
        (raft_topology.validate_raft_voter_id_list ["britton-desktop", "aspen1"])
        "odd number >= 3 (3 or 5)",
      onix.testing.assert_error_contains
        (raft_topology.validate_raft_voter_id_list ["britton-desktop", "aspen1", "aspen2", "aspen3"])
        "odd number >= 3 (3 or 5)",
      onix.testing.assert_error_contains
        (raft_topology.validate_raft_voter_id_list ["britton-desktop", "aspen1", "aspen1"])
        "duplicate voter IDs",
      # Negative: empty/whitespace voter IDs and malformed/empty lan_ipv4 & endpoint_id fail closed
      onix.testing.assert_error_contains
        (raft_topology.validate_raft_voter_topology { "" = default_3.britton-desktop, "   " = default_3.aspen1, aspen3 = default_3.aspen3 })
        "empty or whitespace voter IDs are forbidden",
      onix.testing.assert_error_contains
        (raft_topology.validate_raft_voter_id_list ["a", "   ", "b"])
        "empty or whitespace voter IDs are forbidden",
      onix.testing.assert_error_contains
        (raft_topology.validate_raft_voter_id_list ["a", "", "b"])
        "empty or whitespace voter IDs are forbidden",
      onix.testing.assert_error_contains
        (
          raft_topology.validate_raft_voter_topology (
            default_3
            & { aspen1 = default_3.aspen1 & { lan_ipv4 | force = "" } }
          )
        )
        "RFC1918 direct LAN lan_ipv4",
      onix.testing.assert_error_contains
        (
          raft_topology.validate_raft_voter_topology (
            default_3
            & { aspen1 = default_3.aspen1 & { lan_ipv4 | force = "100.82.25.30" } }
          )
        )
        "RFC1918 direct LAN lan_ipv4",
      onix.testing.assert_error_contains
        (
          raft_topology.validate_raft_voter_topology (
            default_3
            & { aspen1 = default_3.aspen1 & { endpoint_id | force = "" } }
          )
        )
        "64-lowercase-hex endpoint_id",
      onix.testing.assert_error_contains
        (
          raft_topology.validate_raft_voter_topology (
            default_3
            & { aspen1 = default_3.aspen1 & { endpoint_id | force = "NOTHEX" } }
          )
        )
        "64-lowercase-hex endpoint_id",
    ]
    |> std.test.assert_all
  in
  # L2-H3: Complete aarch64-linux CatalogLock for britton-mac-pro (100% parity with britton-mac-pro-packages.json + aspen-vault + onixos-rescue + mantle alias)
  let britton_mac_pro_catalog_lock_tests =
    let lock = import "host/britton-mac-pro-catalog.lock.ncl" in
    let macpro_pkg_index = import "host/britton-mac-pro-packages.json" in
    let store_path_re = "^/(nix|mantle)/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+$" in
    let blake3_re = "^[0-9a-f]{64}$" in
    let sri_hash_re = "^(sha256|blake3)-[A-Za-z0-9+/]{43}=$" in
    let source_rev_re = "^[A-Za-z0-9._/@:+-]+$" in
    let allowed_entry_fields = ["blake3", "nar_hash", "outputs", "source_rev", "store_path", "system"] in
    let pkg_entries = std.record.to_array lock.packages in
    let all_entries_valid =
      pkg_entries
      |> std.array.all (fun pair =>
        let e = pair.value in
        let fields_ok =
          std.record.fields e
          |> std.array.all (fun f => std.array.elem f allowed_entry_fields)
        in
        fields_ok
        && std.is_string e.store_path
        && !(std.string.contains ".." e.store_path)
        && std.string.is_match store_path_re e.store_path
        && std.is_string e.blake3
        && std.string.is_match blake3_re e.blake3
        && e.system == 'Aarch64Linux
        && std.is_string e.source_rev
        && std.string.length e.source_rev > 0
        && !(std.string.contains ".." e.source_rev)
        && std.string.is_match source_rev_re e.source_rev
        && std.is_string e.nar_hash
        && std.string.is_match sri_hash_re e.nar_hash
        && std.is_array e.outputs
        && std.array.length e.outputs > 0
      )
    in
    let macpro_pkg_index_names = std.record.fields macpro_pkg_index.packages in
    let index_parity_ok =
      macpro_pkg_index_names
      |> std.array.all (fun name =>
        std.record.has_field name lock.packages
        && (std.record.get name lock.packages).store_path == std.record.get name macpro_pkg_index.packages
      )
    in
    let macpro_service_pkg_keys =
      britton_mac_pro_host_inventory.instances
      |> std.record.values
      |> std.array.flat_map (fun inst_def =>
        if !(std.record.has_field inst_def.service service_catalog) then
          []
        else
          let mod = std.record.get inst_def.service service_catalog in
          if std.record.has_field "packages" mod.interface then
            mod.interface.packages |> std.array.map pkg_key
          else
            []
      )
    in
    let macpro_unit_packages_covered =
      macpro_service_pkg_keys
      |> std.array.all (fun name => std.record.has_field name lock.packages)
    in
    let macpro_required_core_pkgs = [
      "noble-fleet-tcb",
      "onix",
      "molten",
      "kiln-fleet",
      "mantle",
      "mantle-bin",
      "aspen-vault",
      "onixos-rescue",
      "onix-noble-qwen3-serve",
    ]
    in
    let macpro_required_core_pkgs_present =
      macpro_required_core_pkgs
      |> std.array.all (fun name => std.record.has_field name lock.packages)
    in
    [
      (std.record.fields lock |> std.array.sort std.string.compare) == ["packages", "schema_version", "system"],
      lock.schema_version == 1,
      lock.system == 'Aarch64Linux,
      std.array.length macpro_pkg_index_names > 0,
      std.array.length pkg_entries >= std.array.length macpro_pkg_index_names,
      macpro_required_core_pkgs_present,
      all_entries_valid,
      index_parity_ok,
      std.array.length macpro_service_pkg_keys > 0,
      macpro_unit_packages_covered,
      lock.packages."noble-fleet-tcb".store_path == "/nix/store/dh6f7g3yl5x7zvnbsdz5f2ax0yzfmlq9-noble-fleet-tcb-npkg-v3-74855007",
      lock.packages.onix.store_path == "/nix/store/s1wzmhc167v716dldbp80y5q26ah2ibd-onix-06f23cb1-aarch64",
      lock.packages.molten.store_path == "/mantle/store/3k52n3qd6c0jvhx3jcm1ygc6sy87pcxl-molten-765772f24-aarch64",
      lock.packages."kiln-fleet".store_path == "/nix/store/xq1h2gvs44g7fi2zfpm1f0rvvmm2lggf-kiln-fleet-27526747-aarch64",
      lock.packages.mantle-bin.store_path == "/mantle/store/7nfdbnb9ipps9md8y4bsvnv6l19b3i0x-mantle-21cae555a-aarch64",
      lock.packages.patchelf.store_path == "/mantle/store/phhplxd5c69qc8anvdr4hq8vrccw2vhl-patchelf-0.18.0-aarch64",
      lock.packages.mantle-bin.store_path == lock.packages.mantle.store_path,
      lock.packages.mantle-bin.blake3 == lock.packages.mantle.blake3,
      "%{lock.packages."aspen-vault".store_path}/bin/aspen-vault" == britton_mac_pro_host_inventory.instances."aspen-vault".roles.host.settings.aspen_vault_bin,
      "%{lock.packages."onixos-rescue".store_path}/bin/onixos-rescue" == britton_mac_pro_host_inventory.instances."onixos-rescue-iroh".roles.host.settings.rescue_source_bin,
    ]
    |> std.test.assert_all
  in
  # L2-H3: 5-host fleet parity & catalog lock contract (onix, molten, mantle-bin, kiln-fleet, noble-fleet-tcb + zero stale overrides)
  let five_host_fleet_parity_tests =
    let required_fleet_pkgs = [
      "onix",
      "molten",
      "mantle-bin",
      "kiln-fleet",
      "noble-fleet-tcb",
    ]
    in
    let pinned_tcb_store_basename = "dh6f7g3yl5x7zvnbsdz5f2ax0yzfmlq9-noble-fleet-tcb-npkg-v3-74855007" in
    let pinned_tcb_store_paths = [
      "/nix/store/%{pinned_tcb_store_basename}",
      "/mantle/store/%{pinned_tcb_store_basename}",
    ]
    in
    let five_hosts = [
      {
        name = "aspen1",
        inv = aspen1_host_inventory,
        lock = import "host/aspen1-catalog.lock.ncl",
        pkg_index = import "host/aspen1-packages.json",
        expected_sys = 'X86_64Linux,
      },
      {
        name = "aspen2",
        inv = host_inventory,
        lock = import "host/aspen2-catalog.lock.ncl",
        pkg_index = import "host/aspen2-packages.json",
        expected_sys = 'X86_64Linux,
      },
      {
        name = "aspen3",
        inv = aspen3_host_inventory,
        lock = import "host/aspen3-catalog.lock.ncl",
        pkg_index = import "host/aspen3-packages.json",
        expected_sys = 'X86_64Linux,
      },
      {
        name = "britton-desktop",
        inv = britton_desktop_host_inventory,
        lock = import "host/britton-desktop-catalog.lock.ncl",
        pkg_index = import "host/britton-desktop-packages.json",
        expected_sys = 'X86_64Linux,
      },
      {
        name = "britton-mac-pro",
        inv = britton_mac_pro_host_inventory,
        lock = import "host/britton-mac-pro-catalog.lock.ncl",
        pkg_index = import "host/britton-mac-pro-packages.json",
        expected_sys = 'Aarch64Linux,
      },
    ]
    in
    let all_five_hosts_have_parity =
      five_hosts
      |> std.array.all (fun h =>
        let has_required =
          required_fleet_pkgs
          |> std.array.all (fun pkg =>
            std.record.has_field pkg h.pkg_index.packages
            && std.record.has_field pkg h.lock.packages
            && (std.record.get pkg h.lock.packages).store_path == std.record.get pkg h.pkg_index.packages
          )
        in
        let hc = (eval_inventory_instance h.name h.inv "host-common" "host").host | onix.host.HostOutput in
        let conv_settings = h.inv.instances."onixos-converged".roles.host.settings in
        let vault_settings = h.inv.instances."aspen-vault".roles.host.settings in
        let vault_bin_ok =
          !(std.record.has_field "aspen_vault_bin" vault_settings)
          || vault_settings.aspen_vault_bin == "%{h.lock.packages."aspen-vault".store_path}/bin/aspen-vault"
        in
        h.lock.schema_version == 1
        && h.lock.system == h.expected_sys
        && has_required
        && std.array.elem h.lock.packages."noble-fleet-tcb".store_path pinned_tcb_store_paths
        && std.array.elem "/nix/store/00000000000000000000000000000000-kiln-fleet" hc.packages
        && !(std.record.has_field "kiln_bin" conv_settings)
        && std.record.has_field "aspen-vault" h.lock.packages
        && vault_bin_ok
      )
    in
    [
      all_five_hosts_have_parity,
    ]
    |> std.test.assert_all
  in
  # Shift-left 4-layer contract for britton-mac-pro Stage 2 Aurora Borealis + 170 GiB UMA:
  # enforces coupled (kernel, kernel_modules, kernel_params, catalog lock) invariants so
  # kernel/ICD ABI drift or missing aurora UMA boot params fail evaluation before deploy.
  let britton_mac_pro_aurora_four_layer_contract_tests =
    let hb = britton_mac_pro_host_inventory.instances."host-base".roles.host.settings in
    let lock = import "host/britton-mac-pro-catalog.lock.ncl" in
    let pkg_index = import "host/britton-mac-pro-packages.json" in
    [
      hb.kernel_version == "7.3.0-21-1-ARCH",
      std.array.elem "aurora" hb.kernel_modules,
      !(std.array.elem "asahi" hb.kernel_modules),
      std.array.elem "ane_t6021" hb.kernel_modules,
      std.array.elem "aurora.client_mem_limit_pct=90" hb.kernel_params,
      std.array.elem "aurora.mem_limit_pct=90" hb.kernel_params,
      std.array.elem "aurora.legacy_rx_util_min=1024" hb.kernel_params,
      std.array.elem "aurora.compute_preempt=0" hb.kernel_params,
      std.array.elem "transparent_hugepage=always" hb.kernel_params,
      britton_mac_pro_host_inventory.instances."mac-pro-mlx-serve".roles.host.settings.cpu_affinity == "4-11 16-23",
      std.string.is_match "linux-aurora-7\\.3\\.0\\.aurora21-1$" lock.packages.kernel.store_path,
      std.string.is_match "linux-aurora-modules-7\\.3\\.0\\.aurora21-1$" lock.packages."kernel-modules".store_path,
      lock.packages."mac-pro-mlx-serve".store_path == pkg_index.packages."mac-pro-mlx-serve",
    ]
    |> std.test.assert_all
  in
  # L6E: 5-host OnixOS inventory wiring for aspen-compute-agent (/run/molten/compute-offer.v1.json) and aspen-vcs
  let aspen_liquid_compute_wiring_tests =
    let five_hosts = [
      { name = "aspen1", inv = aspen1_host_inventory, iface = "enp191s0" },
      { name = "aspen2", inv = host_inventory, iface = "enp191s0" },
      { name = "aspen3", inv = aspen3_host_inventory, iface = "eth0" },
      { name = "britton-desktop", inv = britton_desktop_host_inventory, iface = "enp13s0" },
      { name = "britton-mac-pro", inv = britton_mac_pro_host_inventory, iface = "end0" },
    ]
    in
    let all_five_hosts_wired =
      five_hosts
      |> std.array.all (fun h =>
        let ca = (eval_inventory_instance h.name h.inv "aspen-compute-agent" "host").host | onix.host.HostOutput in
        let vcs = (eval_inventory_instance h.name h.inv "aspen-vcs" "host").host | onix.host.HostOutput in
        let ca_svc = ca.units."aspen-compute-agent.service".sections.Service in
        let vcs_svc = vcs.units."aspen-vcs-gateway.service".sections.Service in
        let ca_doc = std.deserialize 'Json ca.files."aspen-fabric/compute-agent.json".text in
        let vcs_doc = std.deserialize 'Json vcs.files."aspen-fabric/vcs-gateway.json".text in
        ca_doc.host == h.name
        && ca_doc.offer_path == "/run/molten/compute-offer.v1.json"
        && std.array.length ca_doc.dataspace.peers == 4
        && ca_svc.Delegate == "yes"
        && ca_svc.RuntimeDirectory == "molten"
        && ca_svc.RuntimeDirectoryMode == "0755"
        && std.string.contains "--offer-path /run/molten/compute-offer.v1.json" ca_svc.ExecStart
        && std.string.contains "--interval-secs 2" ca_svc.ExecStart
        && ca.firewall.allowed_udp_ports == []
        && (std.record.get h.iface ca.firewall.interfaces).allowed_udp_ports == [9432]
        && vcs_doc.host == h.name
        && vcs_doc.listen_address == "127.0.0.1:9434"
        && std.array.length vcs_doc.iroh.peers == 4
        && std.string.contains "--listen 127.0.0.1:9434" vcs_svc.ExecStart
        && vcs.firewall.allowed_udp_ports == []
        && (std.record.get h.iface vcs.firewall.interfaces).allowed_udp_ports == [9435]
      )
    in
    let all_five_hosts_rex_wired =
      five_hosts
      |> std.array.all (fun h =>
        let rx = (eval_inventory_instance h.name h.inv "rex" "host").host | onix.host.HostOutput in
        let rx_svc = rx.user_units."rex.service".sections.Service in
        std.string.contains "--config /etc/rex/init.lua" rx_svc.ExecStart
        && std.string.contains "--extra-listen tailnet-serve://%t/rex/tailnet.sock" rx_svc.ExecStart
        && rx_svc."X-RestartIfChanged" == "false"
        && rx_svc."X-StopIfChanged" == "false"
        && std.record.has_field "rex/init.lua" rx.files
        && std.record.has_field "rex/auto-resurrect.nu" rx.files
        && std.record.has_field "rex-tailscale-serve.service" rx.units
        && std.record.has_field "rex-auto-resurrect.service" rx.user_units
        && !(std.string.contains "iroh://aspen" rx.files."rex/hosts-seed.nu".text)
      )
    in
    let aspen3_rex = (eval_inventory_instance "aspen3" aspen3_host_inventory "rex" "host").host | onix.host.HostOutput in
    let aspen3_rex_port_mesh_ok =
      aspen3_rex.environment.REX_NIRI_PORT_MESH_BASE_URL == "https://aspen3-1.bison-tailor.ts.net:7444"
      && std.string.contains "--https=7444" aspen3_rex.files."rex/tailscale-serve.nu".text
      && std.string.contains "http://127.0.0.1:18080" aspen3_rex.files."rex/tailscale-serve.nu".text
    in
    [
      all_five_hosts_wired,
      all_five_hosts_rex_wired,
      aspen3_rex_port_mesh_ok,
    ]
    |> std.test.assert_all
  in
  # Shift-left host User contract regression check:
  # enforces that NO OnixOS service module emits a disallowed `groups` (or unknown/camelCase)
  # field inside `host.users.<name>` — every user record must conform to `lib/host.ncl`'s
  # `User` contract (using `extra_groups`, never `groups`).
  let host_user_contract_tests =
    let five_hosts = [
      { name = "aspen1", inv = aspen1_host_inventory, audit = aspen1_audit },
      { name = "aspen2", inv = host_inventory, audit = aspen2_audit },
      { name = "aspen3", inv = aspen3_host_inventory, audit = aspen3_audit },
      { name = "britton-desktop", inv = britton_desktop_host_inventory, audit = britton_desktop_audit },
      { name = "britton-mac-pro", inv = britton_mac_pro_host_inventory, audit = britton_mac_pro_audit },
    ]
    in
    let all_five_hosts_users_valid =
      five_hosts
      |> std.array.all (fun h =>
        h.audit.host_users_valid && h.audit.audited_host_users > 0
      )
    in
    let compute_and_vcs_users_clean =
      five_hosts
      |> std.array.all (fun h =>
        let ca_users = (eval_inventory_instance h.name h.inv "aspen-compute-agent" "host").host.users in
        let vcs_users = (eval_inventory_instance h.name h.inv "aspen-vcs" "host").host.users in
        let ca_ok =
          ca_users
          |> std.record.values
          |> std.array.all (fun u =>
            !(std.record.has_field "groups" u)
            && std.record.has_field "extra_groups" u
            && std.is_array u.extra_groups
          )
        in
        let vcs_ok =
          vcs_users
          |> std.record.values
          |> std.array.all (fun u => !(std.record.has_field "groups" u))
        in
        std.array.length (std.record.fields ca_users) > 0
        && std.array.length (std.record.fields vcs_users) > 0
        && ca_ok
        && vcs_ok
      )
    in
    let wireless_host =
      (eval_inventory_instance "aspen3" aspen3_host_inventory "wireless-iwd-bluetooth" "host").host
    in
    let wireless_avahi_host =
      (
        eval_service
          "wireless-iwd-bluetooth"
          'host
          "aspen3"
          "wireless-iwd-bluetooth"
          { mdns_mode = "avahi" }
      ).host
    in
    let wireless_users_clean =
      (
        !(std.record.has_field "users" wireless_host)
        || (
          wireless_host.users
          |> std.record.values
          |> std.array.all (fun u => !(std.record.has_field "groups" u))
        )
      )
      && std.record.has_field "users" wireless_avahi_host
      && std.array.length (std.record.fields wireless_avahi_host.users) > 0
      && (
        wireless_avahi_host.users
        |> std.record.fields
        |> std.array.all (fun uname =>
          validate_host_user_record
            "wireless-iwd-bluetooth/avahi"
            uname
            (std.record.get uname wireless_avahi_host.users)
          == 'Ok
        )
      )
    in
    [
      # Positive: every service placed across all 5 hosts emits only valid lib/host.ncl User fields
      all_five_hosts_users_valid,
      compute_and_vcs_users_clean,
      wireless_users_clean,
      onix.testing.assert_ok (
        validate_host_user_record
          "positive-self-test"
          "aspen-compute"
          {
            uid = 991,
            group = "aspen-compute",
            extra_groups = ["video", "render"],
            description = "Aspen Compute service user",
            home = "/var/lib/aspen-compute",
            shell = "/run/current-system/sw/bin/nologin",
            hashed_password = "!",
            hashed_password_file = "/run/artifacts/aspen-compute/password-hash",
            authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAItest"],
            create_home = false,
          }
      ),
      # Negative: fail-closed regression proofs across all 10 lib/host.ncl User contract fields
      onix.testing.assert_error_contains
        (validate_host_user_record "negative-self-test" "aspen-compute" { group = "aspen-compute", groups = ["video", "render"] })
        "disallowed field 'groups'",
      onix.testing.assert_error_contains
        (validate_host_user_record "negative-self-test" "svc" { group = "svc", extraGroups = ["wheel"] })
        "unknown User contract field",
      onix.testing.assert_error_contains
        (validate_host_user_record "negative-self-test" "svc" { extra_groups = ["video"] })
        "missing required field 'group'",
      onix.testing.assert_error_contains
        (validate_host_user_record "negative-self-test" "svc" { group = "" })
        ".group must be a non-empty String",
      onix.testing.assert_error_contains
        (validate_host_user_record "negative-self-test" "svc" { group = 42 })
        ".group must be a non-empty String",
      onix.testing.assert_error_contains
        (validate_host_user_record "negative-self-test" "svc" { group = "svc", extra_groups = "video" })
        ".extra_groups must be an Array String",
      onix.testing.assert_error_contains
        (validate_host_user_record "negative-self-test" "svc" { group = "svc", extra_groups = [123] })
        ".extra_groups must be an Array String",
      onix.testing.assert_error_contains
        (validate_host_user_record "negative-self-test" "svc" { group = "svc", uid = -1 })
        ".uid must be a non-negative integer",
      onix.testing.assert_error_contains
        (validate_host_user_record "negative-self-test" "svc" { group = "svc", uid = 1.5 })
        ".uid must be a non-negative integer",
      onix.testing.assert_error_contains
        (validate_host_user_record "negative-self-test" "svc" { group = "svc", create_home = "yes" })
        ".create_home must be a Bool",
      onix.testing.assert_error_contains
        (validate_host_user_record "negative-self-test" "svc" { group = "svc", hashed_password_file = "relative/pass" })
        ".hashed_password_file must be a non-empty absolute path String",
      onix.testing.assert_error_contains
        (validate_host_user_record "negative-self-test" "svc" { group = "svc", description = 7 })
        ".description must be a String",
      onix.testing.assert_error_contains
        (validate_host_user_record "negative-self-test" "svc" { group = "svc", authorized_keys = "ssh-ed25519 ..." })
        ".authorized_keys must be an Array String",
    ]
    |> std.test.assert_all
  in
  # Nix-Elimination Monotonic Ratchets (#1 nixos_hosts, #2 nixpkgs_roots, #2A first-party source_rev, #6 /nix/store prefix).
  # Ceilings are locked at exact observed baselines with ZERO headroom — they may only decrease.
  let nix_elimination_ratchet_data =
    let first_party_fleet_pkgs = [
      "onix",
      "molten",
      "mantle-bin",
      "kiln-fleet",
      "noble-fleet-tcb",
    ]
    in
    let starts_with = fun prefix s =>
      let plen = std.string.length prefix in
      std.is_string s
      && std.string.length s >= plen
      && std.string.substring 0 plen s == prefix
    in
    let fleet_ratchet_hosts = [
      {
        name = "aspen1",
        live_os = 'onixos,
        inv = aspen1_host_inventory,
        lock = import "host/aspen1-catalog.lock.ncl",
        max_nixpkgs_roots = 126,
        max_nix_store_paths = 161,
      },
      {
        name = "aspen2",
        live_os = 'onixos,
        inv = host_inventory,
        lock = import "host/aspen2-catalog.lock.ncl",
        max_nixpkgs_roots = 112,
        max_nix_store_paths = 144,
      },
      {
        name = "aspen3",
        live_os = 'onixos,
        inv = aspen3_host_inventory,
        lock = import "host/aspen3-catalog.lock.ncl",
        max_nixpkgs_roots = 145,
        max_nix_store_paths = 160,
      },
      {
        name = "britton-desktop",
        live_os = 'nixos,
        inv = britton_desktop_host_inventory,
        lock = import "host/britton-desktop-catalog.lock.ncl",
        max_nixpkgs_roots = 126,
        max_nix_store_paths = 164,
      },
      {
        name = "britton-mac-pro",
        live_os = 'onixos,
        inv = britton_mac_pro_host_inventory,
        lock = import "host/britton-mac-pro-catalog.lock.ncl",
        max_nixpkgs_roots = 83,
        max_nix_store_paths = 107,
      },
    ]
    in
    let per_host_stats =
      fleet_ratchet_hosts
      |> std.array.map (fun h =>
        let pkgs = std.record.values h.lock.packages in
        let nixpkgs_root_count =
          pkgs
          |> std.array.filter (fun p => starts_with "nixpkgs/" p.source_rev)
          |> std.array.length
        in
        let nix_store_path_count =
          pkgs
          |> std.array.filter (fun p => starts_with "/nix/store/" p.store_path)
          |> std.array.length
        in
        let mantle_store_path_count =
          pkgs
          |> std.array.filter (fun p => starts_with "/mantle/store/" p.store_path)
          |> std.array.length
        in
        let prefixes_valid =
          pkgs
          |> std.array.all (fun p =>
            starts_with "/nix/store/" p.store_path || starts_with "/mantle/store/" p.store_path
          )
        in
        let fp_zero_nixpkgs =
          first_party_fleet_pkgs
          |> std.array.all (fun pkg_name =>
            std.record.has_field pkg_name h.lock.packages
            && (
              let entry = std.record.get pkg_name h.lock.packages in
              std.string.length entry.source_rev > 0
              && !(starts_with "nixpkgs/" entry.source_rev)
            )
          )
        in
        let machine_rec = std.record.get h.name h.inv.machines in
        let inv_ready =
          machine_rec.class == 'onixos && machine_rec.onixos.runtime == 'systemd_host
        in
        {
          name = h.name,
          live_os = if h.live_os == 'nixos then "nixos" else "onixos",
          total_packages = std.array.length pkgs,
          nixpkgs_roots = nixpkgs_root_count,
          max_nixpkgs_roots = h.max_nixpkgs_roots,
          nix_store_paths = nix_store_path_count,
          max_nix_store_paths = h.max_nix_store_paths,
          mantle_store_paths = mantle_store_path_count,
          all_store_prefixes_valid = prefixes_valid,
          first_party_zero_nixpkgs = fp_zero_nixpkgs,
          onixos_inv_ready = inv_ready,
          nixpkgs_ratchet_ok = nixpkgs_root_count <= h.max_nixpkgs_roots,
          nix_store_ratchet_ok = nix_store_path_count <= h.max_nix_store_paths,
        }
      )
    in
    let nixos_names =
      per_host_stats
      |> std.array.filter (fun s => s.live_os == "nixos")
      |> std.array.map (fun s => s.name)
    in
    let converged_names =
      per_host_stats
      |> std.array.filter (fun s => s.live_os == "onixos")
      |> std.array.map (fun s => s.name)
    in
    let fleet_nixpkgs_roots =
      per_host_stats |> std.array.fold_left (fun acc s => acc + s.nixpkgs_roots) 0
    in
    let fleet_nix_store_paths =
      per_host_stats |> std.array.fold_left (fun acc s => acc + s.nix_store_paths) 0
    in
    let ratchet_metrics = {
      nixos_hosts = std.array.length nixos_names,
      max_nixos_hosts = 1,
      converged_onixos_hosts = std.array.length converged_names,
      min_converged_onixos_hosts = 4,
      nixos_host_names = nixos_names,
      converged_onixos_host_names = converged_names,
      total_nixpkgs_roots = fleet_nixpkgs_roots,
      max_total_nixpkgs_roots = 592,
      total_nix_store_paths = fleet_nix_store_paths,
      max_total_nix_store_paths = 753,
      per_host =
        per_host_stats
        |> std.array.map (fun s =>
          {
            field = s.name,
            value = {
              live_os = s.live_os,
              total_packages = s.total_packages,
              nixpkgs_roots = s.nixpkgs_roots,
              max_nixpkgs_roots = s.max_nixpkgs_roots,
              nix_store_paths = s.nix_store_paths,
              max_nix_store_paths = s.max_nix_store_paths,
              mantle_store_paths = s.mantle_store_paths,
            },
          }
        )
        |> std.record.from_array,
    }
    in
    let assertions =
      [
        # Ratchet #1: nixos_hosts <= 1 (only britton-desktop permitted until physical cutover; 4 converged hosts locked)
        std.array.length per_host_stats == 5,
        ratchet_metrics.nixos_hosts <= 1,
        ratchet_metrics.converged_onixos_hosts >= 4,
        nixos_names |> std.array.all (fun name => name == "britton-desktop"),
        ["aspen1", "aspen2", "aspen3", "britton-mac-pro"]
          |> std.array.all (fun name => std.array.elem name converged_names),
        per_host_stats |> std.array.all (fun s => s.onixos_inv_ready),
        # Ratchet #2: per-host and fleet-total nixpkgs/* source_rev counts <= exact baseline (zero headroom)
        per_host_stats |> std.array.all (fun s => s.nixpkgs_ratchet_ok),
        fleet_nixpkgs_roots <= 592,
        # Ratchet #2A: every first-party fleet package across all 5 hosts has non-nixpkgs source_rev
        per_host_stats |> std.array.all (fun s => s.first_party_zero_nixpkgs),
        # Ratchet #6: per-host and fleet-total /nix/store/ store_path counts <= exact baseline (zero headroom)
        per_host_stats |> std.array.all (fun s => s.nix_store_ratchet_ok),
        per_host_stats |> std.array.all (fun s => s.all_store_prefixes_valid),
        fleet_nix_store_paths <= 753,
      ]
      |> std.test.assert_all
    in
    {
      passed = assertions,
      metrics = ratchet_metrics,
    }
  in
  let mantle_ratchet_scheduler_wiring_tests =
    let aspen2_out = eval_inventory_instance "aspen2" host_inventory "mantle-ratchet-scheduler" "host" in
    let aspen3_out = eval_inventory_instance "aspen3" aspen3_host_inventory "mantle-ratchet-scheduler" "host" in
    let macpro_out = eval_inventory_instance "britton-mac-pro" britton_mac_pro_host_inventory "mantle-ratchet-scheduler" "host" in
    let aspen2_host = aspen2_out.host | onix.host.HostOutput in
    let aspen3_host = aspen3_out.host | onix.host.HostOutput in
    let macpro_host = macpro_out.host | onix.host.HostOutput in
    let aspen2_svc = aspen2_host.units."mantle-ratchet-scheduler.service".sections.Service in
    let aspen2_timer = aspen2_host.units."mantle-ratchet-scheduler.timer".sections.Timer in
    let aspen3_svc = aspen3_host.units."mantle-ratchet-scheduler.service".sections.Service in
    let aspen3_timer = aspen3_host.units."mantle-ratchet-scheduler.timer".sections.Timer in
    let macpro_svc = macpro_host.units."mantle-ratchet-scheduler.service".sections.Service in
    let macpro_timer = macpro_host.units."mantle-ratchet-scheduler.timer".sections.Timer in
    let aspen2_settings = host_inventory.instances."mantle-ratchet-scheduler".roles.host.settings in
    let aspen3_settings = aspen3_host_inventory.instances."mantle-ratchet-scheduler".roles.host.settings in
    let macpro_settings = britton_mac_pro_host_inventory.instances."mantle-ratchet-scheduler".roles.host.settings in
    [
      # Strictly JSON-serializable inventory settings on all 3 hosts (aspen2, aspen3, britton-mac-pro)
      std.is_string (std.serialize 'Json aspen2_settings),
      std.is_string (std.serialize 'Json aspen3_settings),
      std.is_string (std.serialize 'Json macpro_settings),
      # aspen2 is primary with 15s jitter, StateDirectory = "mantle-ratchet", and "-"-prefixed ReadWritePaths
      aspen2_settings.host_role == "primary",
      aspen2_settings.schedule_interval == "15min",
      aspen2_settings.randomized_delay_sec == "15s",
      std.record.has_field "mantle-ratchet-scheduler.service" aspen2_host.units,
      std.record.has_field "mantle-ratchet-scheduler.timer" aspen2_host.units,
      std.record.has_field "mantle-ratchet/lattice-config.ncl" aspen2_host.files,
      std.record.has_field "mantle-ratchet/run-scheduler-tick.nu" aspen2_host.files,
      aspen2_svc.StateDirectory == "mantle-ratchet",
      aspen2_svc.ReadWritePaths |> std.array.all (fun p => std.string.is_match "^-" p),
      std.array.elem "-/var/lib/mantle-ratchet" aspen2_svc.ReadWritePaths,
      std.array.elem "MANTLE_RATCHET_HOST_ROLE=primary" aspen2_svc.Environment,
      aspen2_timer.OnUnitActiveSec == "15min",
      aspen2_timer.RandomizedDelaySec == "15s",
      aspen2_host.units."mantle-ratchet-scheduler.timer".wanted_by == ["timers.target"],
      # aspen3 is staggered failover with 180s jitter, StateDirectory = "mantle-ratchet", and "-"-prefixed ReadWritePaths
      aspen3_settings.host_role == "failover",
      aspen3_settings.schedule_interval == "15min",
      aspen3_settings.randomized_delay_sec == "180s",
      std.record.has_field "mantle-ratchet-scheduler.service" aspen3_host.units,
      std.record.has_field "mantle-ratchet-scheduler.timer" aspen3_host.units,
      aspen3_svc.StateDirectory == "mantle-ratchet",
      aspen3_svc.ReadWritePaths |> std.array.all (fun p => std.string.is_match "^-" p),
      std.array.elem "-/var/lib/mantle-ratchet" aspen3_svc.ReadWritePaths,
      std.array.elem "MANTLE_RATCHET_HOST_ROLE=failover" aspen3_svc.Environment,
      aspen3_timer.OnUnitActiveSec == "15min",
      aspen3_timer.RandomizedDelaySec == "180s",
      aspen3_host.units."mantle-ratchet-scheduler.timer".wanted_by == ["timers.target"],
      # britton-mac-pro is staggered failover with 120s jitter, StateDirectory = "mantle-ratchet", and "-"-prefixed ReadWritePaths
      macpro_settings.host_role == "failover",
      macpro_settings.schedule_interval == "15min",
      macpro_settings.randomized_delay_sec == "120s",
      std.record.has_field "mantle-ratchet-scheduler.service" macpro_host.units,
      std.record.has_field "mantle-ratchet-scheduler.timer" macpro_host.units,
      std.record.has_field "mantle-ratchet/lattice-config.ncl" macpro_host.files,
      std.record.has_field "mantle-ratchet/run-scheduler-tick.nu" macpro_host.files,
      macpro_svc.StateDirectory == "mantle-ratchet",
      macpro_svc.ReadWritePaths |> std.array.all (fun p => std.string.is_match "^-" p),
      std.array.elem "-/var/lib/mantle-ratchet" macpro_svc.ReadWritePaths,
      std.array.elem "MANTLE_RATCHET_HOST_ROLE=failover" macpro_svc.Environment,
      macpro_timer.OnUnitActiveSec == "15min",
      macpro_timer.RandomizedDelaySec == "120s",
      macpro_host.units."mantle-ratchet-scheduler.timer".wanted_by == ["timers.target"],
      # Zero Clan vars across all 5 fleet hosts (including aspen1 and britton-desktop converged OnixOS target inventories)
      credentials.assert_zero_clan_vars aspen2_out,
      credentials.assert_zero_clan_vars aspen3_out,
      credentials.assert_zero_clan_vars macpro_out,
      std.record.has_field "mantle-ratchet-scheduler" aspen1_host_inventory.instances,
      std.record.has_field "mantle-ratchet-scheduler" britton_desktop_host_inventory.instances,
      credentials.assert_zero_clan_vars (eval_inventory_instance "aspen1" aspen1_host_inventory "mantle-ratchet-scheduler" "host"),
      credentials.assert_zero_clan_vars (eval_inventory_instance "britton-desktop" britton_desktop_host_inventory "mantle-ratchet-scheduler" "host"),
    ]
    |> std.test.assert_all
  in
  let mantle_ca_plane_convergence_tests =
    let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
    let converged_services = [
      "mantle-ca-plane",
      "aspen-vault",
      "onix-creds-agent",
      "mantle-ratchet-scheduler",
      "mantle-daemon",
    ]
    in
    let aspen2_ca_out = eval_inventory_instance "aspen2" host_inventory "mantle-ca-plane" "host" in
    let aspen3_ca_out = eval_inventory_instance "aspen3" aspen3_host_inventory "mantle-ca-plane" "host" in
    let macpro_ca_out = eval_inventory_instance "britton-mac-pro" britton_mac_pro_host_inventory "mantle-ca-plane" "host" in
    let aspen2_ca_host = aspen2_ca_out.host | onix.host.HostOutput in
    let aspen3_ca_host = aspen3_ca_out.host | onix.host.HostOutput in
    let macpro_ca_host = macpro_ca_out.host | onix.host.HostOutput in
    let aspen2_ca_manifest = std.deserialize 'Json aspen2_ca_host.files."mantle-ca/ca-plane.json".text in
    let aspen3_ca_manifest = std.deserialize 'Json aspen3_ca_host.files."mantle-ca/ca-plane.json".text in
    let macpro_ca_manifest = std.deserialize 'Json macpro_ca_host.files."mantle-ca/ca-plane.json".text in
    let aspen2_ucan_policy = std.deserialize 'Json aspen2_ca_host.files."mantle-ca/ucan-policy.json".text in
    let aspen3_ucan_policy = std.deserialize 'Json aspen3_ca_host.files."mantle-ca/ucan-policy.json".text in
    let macpro_ucan_policy = std.deserialize 'Json macpro_ca_host.files."mantle-ca/ucan-policy.json".text in
    let aspen2_ca_unit = aspen2_ca_host.units."mantle-ca-sync.service".sections.Unit in
    let aspen2_ca_timer = aspen2_ca_host.units."mantle-ca-sync.timer".sections.Timer in
    let aspen3_ca_timer = aspen3_ca_host.units."mantle-ca-sync.timer".sections.Timer in
    let macpro_ca_unit = macpro_ca_host.units."mantle-ca-sync.service".sections.Unit in
    let macpro_ca_timer = macpro_ca_host.units."mantle-ca-sync.timer".sections.Timer in
    let aspen2_stack_outs =
      converged_services
      |> std.array.map (fun svc => eval_inventory_instance "aspen2" host_inventory svc "host")
    in
    let aspen3_stack_outs =
      converged_services
      |> std.array.map (fun svc => eval_inventory_instance "aspen3" aspen3_host_inventory svc "host")
    in
    let macpro_stack_outs =
      converged_services
      |> std.array.map (fun svc => eval_inventory_instance "britton-mac-pro" britton_mac_pro_host_inventory svc "host")
    in
    let aspen2_ratchet_script =
      (eval_inventory_instance "aspen2" host_inventory "mantle-ratchet-scheduler" "host").host.files."mantle-ratchet/run-scheduler-tick.nu".text
    in
    let aspen3_ratchet_script =
      (eval_inventory_instance "aspen3" aspen3_host_inventory "mantle-ratchet-scheduler" "host").host.files."mantle-ratchet/run-scheduler-tick.nu".text
    in
    let macpro_ratchet_script =
      (eval_inventory_instance "britton-mac-pro" britton_mac_pro_host_inventory "mantle-ratchet-scheduler" "host").host.files."mantle-ratchet/run-scheduler-tick.nu".text
    in
    [
      # aspen2 (primary), aspen3 (failover), and britton-mac-pro (failover) wire all 5 CA-plane convergence services with zero Nix packages and JSON-serializable configs
      converged_services
        |> std.array.all (fun svc =>
          std.record.has_field svc host_inventory.instances
          && std.record.has_field svc aspen3_host_inventory.instances
          && std.record.has_field svc britton_mac_pro_host_inventory.instances
          && !(std.array.any has_nix_pkg (std.record.get svc service_catalog).interface.packages)
          && std.is_string (std.serialize 'Json (std.record.get svc host_inventory.instances).roles.host.settings)
          && std.is_string (std.serialize 'Json (std.record.get svc aspen3_host_inventory.instances).roles.host.settings)
          && std.is_string (std.serialize 'Json (std.record.get svc britton_mac_pro_host_inventory.instances).roles.host.settings)
        ),
      # Zero Clan vars across every converged service on aspen2, aspen3, and britton-mac-pro
      aspen2_stack_outs |> std.array.all credentials.assert_zero_clan_vars,
      aspen3_stack_outs |> std.array.all credentials.assert_zero_clan_vars,
      macpro_stack_outs |> std.array.all credentials.assert_zero_clan_vars,
      # Primary (aspen2) 6-layer manifest, /mantle/store provisioning, UCAN policy, unit ordering, and 10s jitter timer
      aspen2_ca_manifest.schema == "mantle.ca-plane-manifest.v1",
      aspen2_ca_manifest.host_name == "aspen2",
      aspen2_ca_manifest.host_role == "primary",
      aspen2_ca_manifest.store_prefix == "/mantle/store",
      aspen2_ca_manifest.mantle_store_dir == "/mantle/store",
      aspen2_ca_manifest.aspen_vault_url == "http://127.0.0.1:8443",
      aspen2_ca_manifest.layer1_store_overlay.store_prefix == "/mantle/store",
      aspen2_ca_manifest.layer1_store_overlay.state_dir == "/var/lib/kiln-mantle/state",
      aspen2_ca_manifest.layer2_tree_cache_dir == "/var/lib/kiln-mantle/trees",
      aspen2_ca_manifest.layer3_hyperstore_dir == "/var/lib/kiln-mantle/hyperstore",
      aspen2_ca_manifest.layer4_receipts_dir == "/var/lib/kiln-mantle/receipts",
      aspen2_ca_manifest.layer5_roots_dir == "/var/lib/kiln-mantle/roots",
      aspen2_ca_manifest.layer6_creds_socket == "/run/onix-creds/socket",
      aspen2_ca_manifest.layer6_zero_clan_vars == true,
      std.array.elem "d /mantle/store 0755 root root -" aspen2_ca_host.tmpfiles,
      std.array.elem "d /var/lib/kiln-mantle/state 0755 brittonr brittonr -" aspen2_ca_host.tmpfiles,
      ca_contracts.assert_no_split_mantle_state_dirs aspen2_ca_out,
      aspen2_ucan_policy.require_ed25519 == true,
      aspen2_ucan_policy.forbid_clan_vars == true,
      aspen2_ucan_policy.max_ttl_secs == 3600,
      std.array.elem "mantle-cas-http.service" aspen2_ca_unit.After,
      std.array.elem "aspen-vault.service" aspen2_ca_unit.After,
      std.array.elem "onix-creds-agent.socket" aspen2_ca_unit.After,
      aspen2_ca_timer.OnBootSec == "45s",
      aspen2_ca_timer.OnUnitActiveSec == "5min",
      aspen2_ca_timer.RandomizedDelaySec == "10s",
      aspen2_ca_timer.Persistent == "true",
      # Failover (aspen3) 6-layer manifest, /mantle/store provisioning, UCAN policy, and 90s staggered timer
      aspen3_ca_manifest.host_name == "aspen3",
      aspen3_ca_manifest.host_role == "failover",
      aspen3_ca_manifest.store_prefix == "/mantle/store",
      aspen3_ca_manifest.mantle_store_dir == "/mantle/store",
      aspen3_ca_manifest.layer6_creds_socket == "/run/onix-creds/socket",
      aspen3_ca_manifest.layer6_zero_clan_vars == true,
      std.array.elem "d /mantle/store 0755 root root -" aspen3_ca_host.tmpfiles,
      std.array.elem "d /var/lib/kiln-mantle/state 0755 brittonr brittonr -" aspen3_ca_host.tmpfiles,
      ca_contracts.assert_no_split_mantle_state_dirs aspen3_ca_out,
      aspen3_ucan_policy.require_ed25519 == true,
      aspen3_ucan_policy.forbid_clan_vars == true,
      aspen3_ca_timer.OnBootSec == "45s",
      aspen3_ca_timer.OnUnitActiveSec == "5min",
      aspen3_ca_timer.RandomizedDelaySec == "90s",
      aspen3_ca_timer.Persistent == "true",
      # Failover (britton-mac-pro) 6-layer manifest, /mantle/store provisioning, UCAN policy, unit ordering, and 60s staggered timer
      macpro_ca_manifest.schema == "mantle.ca-plane-manifest.v1",
      macpro_ca_manifest.host_name == "britton-mac-pro",
      macpro_ca_manifest.host_role == "failover",
      macpro_ca_manifest.store_prefix == "/mantle/store",
      macpro_ca_manifest.mantle_store_dir == "/mantle/store",
      macpro_ca_manifest.aspen_vault_url == "http://127.0.0.1:8443",
      macpro_ca_manifest.layer1_store_overlay.store_prefix == "/mantle/store",
      macpro_ca_manifest.layer6_creds_socket == "/run/onix-creds/socket",
      macpro_ca_manifest.layer6_zero_clan_vars == true,
      std.array.elem "d /mantle/store 0755 root root -" macpro_ca_host.tmpfiles,
      std.array.elem "d /var/lib/kiln-mantle/state 0755 brittonr brittonr -" macpro_ca_host.tmpfiles,
      ca_contracts.assert_no_split_mantle_state_dirs macpro_ca_out,
      macpro_ucan_policy.require_ed25519 == true,
      macpro_ucan_policy.forbid_clan_vars == true,
      macpro_ucan_policy.max_ttl_secs == 3600,
      std.array.elem "mantle-cas-http.service" macpro_ca_unit.After,
      std.array.elem "aspen-vault.service" macpro_ca_unit.After,
      std.array.elem "onix-creds-agent.socket" macpro_ca_unit.After,
      macpro_ca_timer.OnBootSec == "45s",
      macpro_ca_timer.OnUnitActiveSec == "5min",
      macpro_ca_timer.RandomizedDelaySec == "60s",
      macpro_ca_timer.Persistent == "true",
      # Ratchet scheduler publishes into the distributed CA Merkle receipt chain on all 3 hosts
      std.string.contains "receipt append --kind ratchet" aspen2_ratchet_script,
      std.string.contains "ca_receipt_digest" aspen2_ratchet_script,
      std.string.contains "receipt append --kind ratchet" aspen3_ratchet_script,
      std.string.contains "ca_receipt_digest" aspen3_ratchet_script,
      std.string.contains "receipt append --kind ratchet" macpro_ratchet_script,
      std.string.contains "ca_receipt_digest" macpro_ratchet_script,
      # All 5 fleet hosts wire mantle-ca-plane and mantle-ratchet-scheduler on their converged OnixOS target inventories
      std.record.has_field "mantle-ca-plane" aspen1_host_inventory.instances,
      std.record.has_field "mantle-ratchet-scheduler" aspen1_host_inventory.instances,
      std.record.has_field "mantle-ca-plane" britton_desktop_host_inventory.instances,
      std.record.has_field "mantle-ratchet-scheduler" britton_desktop_host_inventory.instances,
    ]
    |> std.test.assert_all
  in
  let fleet_all_8_ca_store_compile_time_ratchet_tests =
    let five_hosts = [
      { name = "aspen1", inv = aspen1_host_inventory },
      { name = "aspen2", inv = host_inventory },
      { name = "aspen3", inv = aspen3_host_inventory },
      { name = "britton-mac-pro", inv = britton_mac_pro_host_inventory },
      { name = "britton-desktop", inv = britton_desktop_host_inventory },
    ]
    in
    let all_five_converged =
      five_hosts
      |> std.array.all (fun h =>
        ca_contracts.assert_host_ca_plane_converged
          h.name
          h.inv
          (fun inst role => eval_inventory_instance h.name h.inv inst role)
      )
    in
    let all_five_no_split_state_dirs =
      five_hosts
      |> std.array.all (fun h =>
        ca_contracts.assert_no_split_mantle_state_dirs [
          eval_inventory_instance h.name h.inv "mantle-fleet" "host",
          eval_inventory_instance h.name h.inv "mantle-ca-plane" "host",
        ]
      )
    in
    let aspen1_legacy = ca_contracts.active_legacy_silos_for_host "aspen1" aspen1_host_inventory in
    let aspen2_legacy = ca_contracts.active_legacy_silos_for_host "aspen2" host_inventory in
    let aspen3_legacy = ca_contracts.active_legacy_silos_for_host "aspen3" aspen3_host_inventory in
    let macpro_legacy = ca_contracts.active_legacy_silos_for_host "britton-mac-pro" britton_mac_pro_host_inventory in
    let desktop_legacy = ca_contracts.active_legacy_silos_for_host "britton-desktop" britton_desktop_host_inventory in
    let aspen2_ca_manifest =
      std.deserialize
        'Json
        ((eval_inventory_instance "aspen2" host_inventory "mantle-ca-plane" "host").host | onix.host.HostOutput).files."mantle-ca/ca-plane.json".text
    in
    let macpro_ca_manifest =
      std.deserialize
        'Json
        ((eval_inventory_instance "britton-mac-pro" britton_mac_pro_host_inventory "mantle-ca-plane" "host").host | onix.host.HostOutput).files."mantle-ca/ca-plane.json".text
    in
    let desktop_ca_manifest =
      std.deserialize
        'Json
        ((eval_inventory_instance "britton-desktop" britton_desktop_host_inventory "mantle-ca-plane" "host").host | onix.host.HostOutput).files."mantle-ca/ca-plane.json".text
    in
    let split_rust_cache_output = {
      host = {
        units."mantle-rust-cache.service".sections.Service = {
          ExecStart = "/run/current-system/sw/bin/mantle --state-dir /var/lib/kiln-mantle/rust-cache-state rust-cache serve",
        },
        tmpfiles = [],
      },
    }
    in
    let split_mantle_store_state_output = {
      host = {
        units = {},
        tmpfiles = ["d /var/lib/kiln-mantle/mantle-store-state 0755 brittonr brittonr -"],
      },
    }
    in
    let split_eval_daemon_output = {
      host = {
        units."mantle-eval.service".sections.Service = {
          ReadWritePaths = ["/var/lib/kiln-mantle/eval-daemon-state"],
        },
        tmpfiles = [],
      },
    }
    in
    let split_mantle_nix_output = {
      host = {
        units."legacy.service".sections.Service = {
          Environment = ["STATE=/var/lib/mantle-nix"],
        },
        tmpfiles = [],
      },
    }
    in
    let split_root_onix_output = {
      host = {
        units."legacy.service".sections.Service = {
          Environment = ["ONIX_MANTLE_STATE_DIR=/root/.local/state/onix"],
        },
        tmpfiles = [],
      },
    }
    in
    let split_crunch_output = {
      host = {
        units."legacy.service".sections.Service = {
          Environment = ["CRUNCH_STATE_DIR=/home/brittonr/.local/state/crunch"],
        },
        tmpfiles = [],
      },
    }
    in
    let mk_lazy_unit_output = fun svc_section => {
      host.units."mantle-lazy-store.service".sections.Service = svc_section,
    }
    in
    let valid_exec_pair = {
      ca_host.files."mantle-ca/exec-mantle.nu" = {
        mode = "0755",
        text = "#!/run/current-system/sw/bin/nu\nexec /mantle/store/x/bin/mantle\n",
      },
      mf_host.units = {
        "mantle-cas-http.service".sections.Service.ExecStart = "/nix/store/0000-nu/bin/nu --no-config-file /etc/mantle-ca/exec-mantle.nu /nix/store/0000-mantle/bin/mantle rust-cache cas-serve",
        "mantle-rust-cache.service".sections.Service.ExecStart = "/nix/store/0000-nu/bin/nu --no-config-file /etc/mantle-ca/exec-mantle.nu /nix/store/0000-mantle/bin/mantle rust-cache serve",
      },
    }
    in
    [
      # All 5 fleet hosts satisfy ALL distributed CA store plane invariants & zero split state dirs at compile time
      all_five_converged,
      all_five_no_split_state_dirs,

      # Exact zero-headroom per-host legacy silo budgets locked across all 5 fleet hosts
      aspen1_legacy == ["borgbackup", "docker", "radicle-node"],
      aspen2_legacy == ["borgbackup", "docker", "grafana", "loki", "music-assistant", "prometheus"],
      aspen3_legacy == ["borgbackup", "docker", "prometheus", "radicle-node", "syncthing"],
      macpro_legacy == [],
      desktop_legacy == ["borgbackup", "docker", "grafana", "loki", "prometheus", "radicle-node", "syncthing"],
      std.array.length aspen1_legacy == ca_contracts.legacy_silo_budgets.aspen1.max,
      std.array.length aspen2_legacy == ca_contracts.legacy_silo_budgets.aspen2.max,
      std.array.length aspen3_legacy == ca_contracts.legacy_silo_budgets.aspen3.max,
      std.array.length macpro_legacy == 0,
      std.array.length desktop_legacy == ca_contracts.legacy_silo_budgets.britton-desktop.max,

      # Item 7 & Layer 10: expanded ca_backed_state_dirs and declarative ca_model_assets across fleet hosts
      aspen2_ca_manifest.ca_backed_state_dirs == ["/etc/prometheus", "/etc/grafana", "/var/lib/hermes-a2a-worker", "/var/lib/mantle-ratchet"],
      macpro_ca_manifest.ca_backed_state_dirs == ["/var/lib/mantle-ratchet", "/var/lib/mac-pro-bench/results"],
      desktop_ca_manifest.ca_backed_state_dirs == ["/etc/prometheus", "/etc/grafana", "/var/lib/kiln-fleet", "/var/lib/swarm-news-site"],
      aspen2_ca_manifest.ca_model_assets == [
        {
          name = "qwen38-flash-next",
          source_path = "/var/lib/llamacpp-server-qwen38-flash-next-aspen2/models",
          chunk_bytes = 4194304,
          root_name = "model-assets-root",
        },
      ],
      macpro_ca_manifest.ca_model_assets == [
        {
          name = "mlx-review-current",
          source_path = "/var/lib/mlx-review/current",
          chunk_bytes = 4194304,
          root_name = "model-assets-root",
        },
        {
          name = "mac-pro-bench-fixtures",
          source_path = "/var/lib/mac-pro-bench/fixtures",
          chunk_bytes = 4194304,
          root_name = "model-assets-root",
        },
      ],
      desktop_ca_manifest.ca_model_assets == [
        {
          name = "supra-router",
          source_path = "/var/lib/llamacpp-server-supra-router",
          chunk_bytes = 4194304,
          root_name = "model-assets-root",
        },
      ],

      # Compile-time contract positive checks
      std.array.length ca_contracts.canonical_replicated_roots == 7,
      onix.testing.assert_ok (ca_contracts.validate_mantle_store_prefix "/mantle/store"),
      onix.testing.assert_ok (ca_contracts.validate_unified_mantle_state_dir "/var/lib/kiln-mantle/state"),
      onix.testing.assert_ok (ca_contracts.validate_bounded_peer_timeout_ms 100),
      onix.testing.assert_ok (ca_contracts.validate_bounded_peer_timeout_ms 1500),
      onix.testing.assert_ok (ca_contracts.validate_bounded_peer_timeout_ms 2500),
      onix.testing.assert_ok (
        ca_contracts.validate_seeded_lazy_store_roots {
          store_paths = ["/mantle/store/mantle-current"],
          substituters = ["http://127.0.0.1:7780", "http://192.168.1.130:7780"],
        }
      ),
      onix.testing.assert_ok (ca_contracts.validate_ca_model_assets aspen2_ca_manifest.ca_model_assets),
      onix.testing.assert_ok (ca_contracts.validate_ca_model_assets macpro_ca_manifest.ca_model_assets),
      onix.testing.assert_ok (ca_contracts.validate_canonical_replicated_roots ca_contracts.canonical_replicated_roots),
      onix.testing.assert_ok (ca_contracts.validate_hyperstore_quorum_count 2),
      onix.testing.assert_ok (ca_contracts.validate_hyperstore_quorum_count 3),
      onix.testing.assert_ok (ca_contracts.validate_legacy_silo_budget "britton-mac-pro" []),
      onix.testing.assert_ok (ca_contracts.validate_legacy_silo_budget "aspen2" aspen2_legacy),
      onix.testing.assert_ok (ca_contracts.validate_host_visible_fuse_mount (mk_lazy_unit_output { Type = "simple", MountFlags = "shared" })),
      onix.testing.assert_ok (ca_contracts.validate_mantle_store_exec_preference valid_exec_pair),

      # Compile-time contract fail-closed negative checks
      onix.testing.assert_error_contains (ca_contracts.validate_mantle_store_prefix "/nix/store") "MantleStorePrefix",
      onix.testing.assert_error_contains (ca_contracts.validate_unified_mantle_state_dir "/root/.local/state/onix") "UnifiedMantleStateDir",
      onix.testing.assert_error_contains (ca_contracts.validate_unified_mantle_state_dir "/home/brittonr/.local/state/crunch") "UnifiedMantleStateDir",
      # (a) Any split state dir fails compile time
      onix.testing.assert_error_contains (ca_contracts.validate_no_split_mantle_state_dirs split_rust_cache_output) "rust-cache-state",
      onix.testing.assert_error_contains (ca_contracts.validate_no_split_mantle_state_dirs split_mantle_store_state_output) "mantle-store-state",
      onix.testing.assert_error_contains (ca_contracts.validate_no_split_mantle_state_dirs split_eval_daemon_output) "eval-daemon-state",
      onix.testing.assert_error_contains (ca_contracts.validate_no_split_mantle_state_dirs split_mantle_nix_output) "/var/lib/mantle-nix",
      onix.testing.assert_error_contains (ca_contracts.validate_no_split_mantle_state_dirs split_root_onix_output) "/root/.local/state/onix",
      onix.testing.assert_error_contains (ca_contracts.validate_no_split_mantle_state_dirs split_crunch_output) "/.local/state/crunch",
      # (b) BoundedPeerTimeoutMs rejects 5000ms and <100ms
      onix.testing.assert_error_contains (ca_contracts.validate_bounded_peer_timeout_ms 5000) "BoundedPeerTimeoutMs",
      onix.testing.assert_error_contains (ca_contracts.validate_bounded_peer_timeout_ms 50) "BoundedPeerTimeoutMs",
      # (c) SeededLazyStoreRoots rejects empty store_paths, empty substituters, bad paths, and public/CGNAT substituters
      onix.testing.assert_error_contains (ca_contracts.validate_seeded_lazy_store_roots { store_paths = [], substituters = ["http://127.0.0.1:7780"] }) "store_paths must be non-empty",
      onix.testing.assert_error_contains (ca_contracts.validate_seeded_lazy_store_roots { store_paths = ["/mantle/store/mantle-current"], substituters = [] }) "substituters must be non-empty",
      onix.testing.assert_error_contains (ca_contracts.validate_seeded_lazy_store_roots { store_paths = ["/tmp/bad"], substituters = ["http://127.0.0.1:7780"] }) "SeededLazyStoreRoots",
      onix.testing.assert_error_contains (ca_contracts.validate_seeded_lazy_store_roots { store_paths = ["/mantle/store/a/../b"], substituters = ["http://127.0.0.1:7780"] }) "SeededLazyStoreRoots",
      onix.testing.assert_error_contains (ca_contracts.validate_seeded_lazy_store_roots { store_paths = ["/mantle/store/mantle-current"], substituters = ["http://100.82.25.30:7780"] }) "RFC1918",
      # (d) CanonicalReplicatedRoots rejects missing app-state-root or model-assets-root
      onix.testing.assert_error_contains (ca_contracts.validate_canonical_replicated_roots ["receipt-chain-head", "lattice-store-root", "pathinfo-root", "tree-main-kiln", "tree-main-onix-core"]) "app-state-root",
      onix.testing.assert_error_contains (ca_contracts.validate_canonical_replicated_roots ["receipt-chain-head", "lattice-store-root", "pathinfo-root", "tree-main-kiln", "tree-main-onix-core", "app-state-root"]) "model-assets-root",
      onix.testing.assert_error_contains (ca_contracts.validate_canonical_replicated_roots ["receipt-chain-head", "lattice-store-root", "pathinfo-root", "tree-main-kiln", "tree-main-onix-core", "model-assets-root"]) "app-state-root",
      # (e) CaModelAssets rejects invalid root_name, forbidden path, out-of-range chunk_bytes, and duplicate names
      onix.testing.assert_error_contains (ca_contracts.validate_ca_model_assets [{ name = "m1", source_path = "/nix/store/aaaa-model", chunk_bytes = 4194304, root_name = "model-assets-root" }]) "CaModelAsset",
      onix.testing.assert_error_contains (ca_contracts.validate_ca_model_assets [{ name = "m1", source_path = "/run/secrets/model", chunk_bytes = 4194304, root_name = "model-assets-root" }]) "CaModelAsset",
      onix.testing.assert_error_contains (ca_contracts.validate_ca_model_assets [{ name = "m1", source_path = "/var/lib/models", chunk_bytes = 1024, root_name = "model-assets-root" }]) "chunk_bytes",
      onix.testing.assert_error_contains (ca_contracts.validate_ca_model_assets [{ name = "m1", source_path = "/var/lib/models", chunk_bytes = 4194304, root_name = "app-state-root" }]) "model-assets-root",
      onix.testing.assert_error_contains (ca_contracts.validate_hyperstore_quorum_count 1) "HyperstoreQuorumCount",
      onix.testing.assert_error_contains (ca_contracts.validate_legacy_silo_budget "britton-mac-pro" ["docker"]) "disallowed legacy stateful service",
      onix.testing.assert_error_contains (ca_contracts.validate_legacy_silo_budget "aspen1" ["borgbackup", "docker", "radicle-node", "prometheus"]) "disallowed legacy stateful service",
      onix.testing.assert_error_contains (ca_contracts.validate_legacy_silo_budget "aspen2" ["borgbackup", "docker", "grafana", "loki", "music-assistant", "prometheus", "syncthing"]) "disallowed legacy stateful service",
      onix.testing.assert_error_contains (ca_contracts.validate_legacy_silo_budget "aspen3" ["borgbackup", "docker", "prometheus", "radicle-node", "syncthing", "grafana"]) "disallowed legacy stateful service",
      onix.testing.assert_error_contains (ca_contracts.validate_legacy_silo_budget "britton-desktop" ["borgbackup", "docker", "grafana", "loki", "prometheus", "radicle-node", "syncthing", "music-assistant"]) "disallowed legacy stateful service",
      # (f) HostVisibleFuseMount rejects missing/non-shared MountFlags and every mount-namespace-isolating directive
      onix.testing.assert_error_contains (ca_contracts.validate_host_visible_fuse_mount (mk_lazy_unit_output { Type = "simple" })) "MountFlags = \"shared\"",
      onix.testing.assert_error_contains (ca_contracts.validate_host_visible_fuse_mount (mk_lazy_unit_output { Type = "simple", MountFlags = "slave" })) "MountFlags = \"shared\"",
      onix.testing.assert_error_contains (ca_contracts.validate_host_visible_fuse_mount (mk_lazy_unit_output { Type = "simple", MountFlags = "shared", ProtectHome = "true" })) "ProtectHome",
      onix.testing.assert_error_contains (ca_contracts.validate_host_visible_fuse_mount (mk_lazy_unit_output { Type = "simple", MountFlags = "shared", InaccessiblePaths = ["/run/secrets"] })) "InaccessiblePaths",
      onix.testing.assert_error_contains (ca_contracts.validate_host_visible_fuse_mount (mk_lazy_unit_output { Type = "simple", MountFlags = "shared", ProtectSystem = "strict" })) "ProtectSystem",
      onix.testing.assert_error_contains (ca_contracts.validate_host_visible_fuse_mount (mk_lazy_unit_output { Type = "simple", MountFlags = "shared", PrivateTmp = "true" })) "PrivateTmp",
      onix.testing.assert_error_contains (ca_contracts.validate_host_visible_fuse_mount (mk_lazy_unit_output { Type = "simple", MountFlags = "shared", PrivateMounts = "true" })) "PrivateMounts",
      onix.testing.assert_error_contains (ca_contracts.validate_host_visible_fuse_mount (mk_lazy_unit_output { Type = "simple", MountFlags = "shared", ReadWritePaths = ["/mantle/lazy-store"] })) "ReadWritePaths",
      onix.testing.assert_error_contains (ca_contracts.validate_host_visible_fuse_mount (mk_lazy_unit_output { Type = "simple", MountFlags = "shared", ReadOnlyPaths = ["/etc"] })) "ReadOnlyPaths",
      onix.testing.assert_error_contains (ca_contracts.validate_host_visible_fuse_mount (mk_lazy_unit_output { Type = "simple", MountFlags = "shared", BindPaths = ["/mantle/store"] })) "BindPaths",
      # (g) MantleStoreExecPreference rejects missing exec-mantle.nu or daemons bypassing /etc/mantle-ca/exec-mantle.nu
      onix.testing.assert_error_contains
        (ca_contracts.validate_mantle_store_exec_preference { ca_host.files = {}, mf_host = valid_exec_pair.mf_host })
        "/etc/mantle-ca/exec-mantle.nu",
      onix.testing.assert_error_contains
        (
          ca_contracts.validate_mantle_store_exec_preference {
            ca_host = valid_exec_pair.ca_host,
            mf_host.units = {
              "mantle-cas-http.service".sections.Service.ExecStart = "/nix/store/0000-mantle/bin/mantle rust-cache cas-serve",
              "mantle-rust-cache.service".sections.Service.ExecStart = valid_exec_pair.mf_host.units."mantle-rust-cache.service".sections.Service.ExecStart,
            },
          }
        )
        "mantle-cas-http.service",
      onix.testing.assert_error_contains
        (
          ca_contracts.validate_mantle_store_exec_preference {
            ca_host = valid_exec_pair.ca_host,
            mf_host.units = {
              "mantle-cas-http.service".sections.Service.ExecStart = valid_exec_pair.mf_host.units."mantle-cas-http.service".sections.Service.ExecStart,
              "mantle-rust-cache.service".sections.Service.ExecStart = "/nix/store/0000-mantle/bin/mantle rust-cache serve",
            },
          }
        )
        "mantle-rust-cache.service",
    ]
    |> std.test.assert_all
  in
  let binfmt_origin_bpf_wiring_tests =
    let inst = host_inventory.instances."binfmt-origin-bpf" in
    let aspen2_pkgs = (import "host/aspen2-packages.json").packages in
    let rendered =
      (
        service_catalog.binfmt-origin-bpf.impl (
          onix.testing.mock_args {
            service = "binfmt-origin-bpf",
            role_name = 'host,
            instance_name = "binfmt-origin-bpf",
            machine_name = "aspen2",
            settings =
              {
                bpf_object_path | default = "/var/lib/mantle-binfmt/mantle_origin.bpf.o",
                bpf_pin_path | default = "/sys/fs/bpf/mantle_origin",
                loader_bin | default = "/var/lib/mantle-binfmt/mantle-origin-load",
                bpftool_bin | default = "",
                handler_name | default = "mantle_origin",
                entry_name | default = "mantle-origin",
                binfmt_flags | default = "",
                require_bpf | default = false,
              }
              & inst.roles.host.settings,
            packages = {
              nushell = aspen2_pkgs.nushell,
              "util-linux-bin" = aspen2_pkgs."util-linux-bin",
            },
          }
        )
      ).output
    in
    let unit = rendered.host.units."binfmt-origin-bpf.service" in
    let act = rendered.host.files."mantle-binfmt/activate-binfmt-origin-bpf.nu" in
    let macpro_inst = britton_mac_pro_host_inventory.instances."binfmt-origin-bpf" in
    [
      std.array.elem "binfmt-origin-bpf" aspen2_host_instance_names,
      inst.service == "binfmt-origin-bpf",
      std.array.elem "aspen2" inst.roles.host.machines,
      inst.roles.host.settings.handler_name == "mantle_origin",
      inst.roles.host.settings.entry_name == "mantle-origin",
      inst.roles.host.settings.require_bpf == false,
      macpro_inst.service == "binfmt-origin-bpf",
      std.array.elem "britton-mac-pro" macpro_inst.roles.host.machines,
      macpro_inst.roles.host.settings.handler_name == "mantle_origin",
      macpro_inst.roles.host.settings.entry_name == "mantle-origin",
      macpro_inst.roles.host.settings.bpf_object_path == "/var/lib/mantle-binfmt/mantle_origin.bpf.o",
      macpro_inst.roles.host.settings.loader_bin == "/var/lib/mantle-binfmt/mantle-origin-load",
      unit.sections.Service.Type == "oneshot",
      unit.sections.Service.RemainAfterExit == "yes",
      std.string.contains "/etc/mantle-binfmt/activate-binfmt-origin-bpf.nu" unit.sections.Service.ExecStart,
      act.mode == "0755",
      std.string.contains "/proc/sys/fs/binfmt_misc/register" act.text,
      std.string.contains "bpf_binprm_set_interp" act.text,
    ]
    |> std.test.assert_all
  in
  let noble_runtime_wave35_wiring_tests =
    let wave35_services = ["noble-execd", "noble-ca-fabric", "noble-iroh-store", "noble-ouroboros"] in
    let aspen2_has_all =
      wave35_services
      |> std.array.all (fun s => std.array.elem s aspen2_host_instance_names)
    in
    let macpro_has_all =
      wave35_services
      |> std.array.all (fun s => std.array.elem s britton_mac_pro_host_instance_names)
    in
    let desktop_has_none =
      wave35_services
      |> std.array.all (fun s => !(std.array.elem s britton_desktop_host_instance_names))
    in
    let aspen3_has_none =
      wave35_services
      |> std.array.all (fun s => !(std.array.elem s aspen3_host_instance_names))
    in
    [
      aspen2_has_all,
      macpro_has_all,
      desktop_has_none,
      aspen3_has_none,
      host_inventory.instances."noble-execd".service == "noble-execd",
      host_inventory.instances."noble-ca-fabric".service == "noble-ca-fabric",
      host_inventory.instances."noble-iroh-store".service == "noble-iroh-store",
      host_inventory.instances."noble-ouroboros".service == "noble-ouroboros",
      britton_mac_pro_host_inventory.instances."noble-execd".service == "noble-execd",
      britton_mac_pro_host_inventory.instances."noble-ca-fabric".service == "noble-ca-fabric",
      britton_mac_pro_host_inventory.instances."noble-iroh-store".service == "noble-iroh-store",
      britton_mac_pro_host_inventory.instances."noble-ouroboros".service == "noble-ouroboros",
      host_inventory.instances."noble-iroh-store".roles.host.settings.author_id == "aspen2",
      britton_mac_pro_host_inventory.instances."noble-iroh-store".roles.host.settings.author_id == "britton-mac-pro",
    ]
    |> std.test.assert_all
  in
  let headless_self_healing_watchdog_tests =
    let self_healing = import "lib/self-healing-boot.ncl" in
    let headless_hosts = [
      { name = "aspen1", inv = aspen1_host_inventory },
      { name = "aspen2", inv = host_inventory },
      { name = "britton-mac-pro", inv = britton_mac_pro_host_inventory },
    ]
    in
    let evaluated_hosts =
      headless_hosts
      |> std.array.map (fun h =>
        let bless = (eval_inventory_instance h.name h.inv "onixos-boot-bless" "host").host | onix.host.HostOutput in
        {
          host_name = h.name,
          inventory = h.inv,
          bless_host_output = bless,
        }
        | self_healing.HeadlessSelfHealingBootContract
      )
    in
    let all_headless_self_healing =
      evaluated_hosts
      |> std.array.all (fun e =>
        let hb = e.inventory.instances."host-base".roles.host.settings in
        let wd_file = e.bless_host_output.files."systemd/system.conf.d/90-onixos-watchdog.conf" in
        onix.testing.assert_ok (self_healing.validate_headless_self_healing_host e)
        && std.array.elem "panic=10" hb.kernel_params
        && !(std.array.elem "panic=0" hb.kernel_params)
        && hb.boot_loader.kind == 'grub
        && hb.boot_loader.generations >= 2
        && hb.boot_loader.commit.enable == true
        && wd_file.mode == "0644"
        && wd_file.user == "root"
        && wd_file.group == "root"
        && std.string.contains "[Manager]" wd_file.text
        && std.string.contains "RuntimeWatchdogSec=60s" wd_file.text
        && std.string.contains "RebootWatchdogSec=2min" wd_file.text
        && std.string.contains "KExecWatchdogSec=2min" wd_file.text
        && std.record.has_field "onixos-boot-bless.service" e.bless_host_output.units
      )
    in
    let valid_entry = std.array.first evaluated_hosts in
    let valid_wd_file = valid_entry.bless_host_output.files."systemd/system.conf.d/90-onixos-watchdog.conf" in
    let valid_hb_settings = valid_entry.inventory.instances."host-base".roles.host.settings in
    let strip_panic = fun params =>
      params |> std.array.filter (fun p => !(std.string.is_match "^panic=" p))
    in
    [
      # Positive: all 3 headless OnixOS hosts (aspen1, aspen2, britton-mac-pro) satisfy
      # compile-time HeadlessSelfHealingBootContract (panic=10 + atomic 0644 watchdog drop-in + GRUB fallback)
      std.array.length evaluated_hosts == 3,
      all_headless_self_healing,

      # Negative: kernel panic auto-reboot contract rejects missing, disabled, negative, or conflicting panic=
      onix.testing.assert_error_contains
        (self_healing.validate_kernel_panic_params (strip_panic valid_hb_settings.kernel_params))
        "missing required 'panic=10'",
      onix.testing.assert_error_contains
        (self_healing.validate_kernel_panic_params ((strip_panic valid_hb_settings.kernel_params) @ ["panic=0"]))
        "panic=0",
      onix.testing.assert_error_contains
        (self_healing.validate_kernel_panic_params (valid_hb_settings.kernel_params @ ["panic=0"]))
        "forbidden/conflicting",
      onix.testing.assert_error_contains
        (self_healing.validate_kernel_panic_params ((strip_panic valid_hb_settings.kernel_params) @ ["panic=-1"]))
        "panic=-1",
      onix.testing.assert_error_contains
        (self_healing.validate_kernel_panic_params ((strip_panic valid_hb_settings.kernel_params) @ ["panic=30"]))
        "panic=30",

      # Negative: systemd manager watchdog drop-in rejects missing file, symlink (no mode), wrong mode/owner,
      # missing [Manager], and missing/disabled RuntimeWatchdogSec / RebootWatchdogSec / KExecWatchdogSec
      onix.testing.assert_error_contains
        (self_healing.validate_watchdog_dropin_file { text = valid_wd_file.text })
        "mode = \"0644\"",
      onix.testing.assert_error_contains
        (self_healing.validate_watchdog_dropin_file { text = valid_wd_file.text, mode = "0600", user = "root", group = "root" })
        "mode = \"0644\"",
      onix.testing.assert_error_contains
        (self_healing.validate_watchdog_dropin_file { text = valid_wd_file.text, mode = "0644", user = "nobody", group = "root" })
        "user must be 'root'",
      onix.testing.assert_error_contains
        (self_healing.validate_watchdog_dropin_file { text = valid_wd_file.text, mode = "0644", user = "root", group = "wheel" })
        "group must be 'root'",
      onix.testing.assert_error_contains
        (
          self_healing.validate_watchdog_dropin_file {
            text = "RuntimeWatchdogSec=60s\nRebootWatchdogSec=2min\nKExecWatchdogSec=2min\n",
            mode = "0644",
            user = "root",
            group = "root",
          }
        )
        "[Manager]",
      onix.testing.assert_error_contains
        (
          self_healing.validate_watchdog_dropin_file {
            text = "[Manager]\nRebootWatchdogSec=2min\nKExecWatchdogSec=2min\n",
            mode = "0644",
            user = "root",
            group = "root",
          }
        )
        "missing required RuntimeWatchdogSec",
      onix.testing.assert_error_contains
        (
          self_healing.validate_watchdog_dropin_file {
            text = "[Manager]\nRuntimeWatchdogSec=0s\nRebootWatchdogSec=2min\nKExecWatchdogSec=2min\n",
            mode = "0644",
            user = "root",
            group = "root",
          }
        )
        "disabled or invalid RuntimeWatchdogSec",
      onix.testing.assert_error_contains
        (
          self_healing.validate_watchdog_dropin_file {
            text = "[Manager]\nRuntimeWatchdogSec=off\nRebootWatchdogSec=2min\nKExecWatchdogSec=2min\n",
            mode = "0644",
            user = "root",
            group = "root",
          }
        )
        "disabled or invalid RuntimeWatchdogSec",
      onix.testing.assert_error_contains
        (
          self_healing.validate_watchdog_dropin_file {
            text = "[Manager]\nRuntimeWatchdogSec=60s\nKExecWatchdogSec=2min\n",
            mode = "0644",
            user = "root",
            group = "root",
          }
        )
        "missing required RebootWatchdogSec",
      onix.testing.assert_error_contains
        (
          self_healing.validate_watchdog_dropin_file {
            text = "[Manager]\nRuntimeWatchdogSec=60s\nRebootWatchdogSec=off\nKExecWatchdogSec=2min\n",
            mode = "0644",
            user = "root",
            group = "root",
          }
        )
        "disabled or invalid RebootWatchdogSec",
      onix.testing.assert_error_contains
        (
          self_healing.validate_watchdog_dropin_file {
            text = "[Manager]\nRuntimeWatchdogSec=60s\nRebootWatchdogSec=2min\n",
            mode = "0644",
            user = "root",
            group = "root",
          }
        )
        "missing required KExecWatchdogSec",
      onix.testing.assert_error_contains
        (
          self_healing.validate_watchdog_dropin_file {
            text = "[Manager]\nRuntimeWatchdogSec=60s\nRebootWatchdogSec=2min\nKExecWatchdogSec=0s\n",
            mode = "0644",
            user = "root",
            group = "root",
          }
        )
        "disabled or invalid KExecWatchdogSec",

      # Negative: full host contract rejects missing onixos-boot-bless instance, missing drop-in,
      # missing onixos-boot-bless.service unit, insufficient fallback generations, or disabled commit
      onix.testing.assert_error_contains
        (
          self_healing.validate_headless_self_healing_host {
            host_name = "headless-no-bless",
            inventory = { instances = std.record.remove "onixos-boot-bless" valid_entry.inventory.instances },
            bless_host_output = valid_entry.bless_host_output,
          }
        )
        "missing onixos-boot-bless instance",
      onix.testing.assert_error_contains
        (
          self_healing.validate_headless_self_healing_host {
            host_name = "headless-no-dropin",
            inventory = valid_entry.inventory,
            bless_host_output = {
              files = {},
              units = valid_entry.bless_host_output.units,
            },
          }
        )
        "missing /etc/systemd/system.conf.d/90-onixos-watchdog.conf",
      onix.testing.assert_error_contains
        (
          self_healing.validate_headless_self_healing_host {
            host_name = "headless-no-unit",
            inventory = valid_entry.inventory,
            bless_host_output = {
              files = valid_entry.bless_host_output.files,
              units = {},
            },
          }
        )
        "missing onixos-boot-bless.service unit",
      onix.testing.assert_error_contains
        (self_healing.validate_boot_fallback_config { kind = 'grub, generations = 1, commit = { enable = true } })
        "generations must be an integer >= 2",
      onix.testing.assert_error_contains
        (self_healing.validate_boot_fallback_config { kind = 'grub, generations = 2, commit = { enable = false } })
        "commit.enable must be true",
    ]
    |> std.test.assert_all
  in
  let mantle_devshell_contract_tests =
    let devshell = import "../mantle-devshell.ncl" in
    let validate_devshell = devshell._validate_devshell in
    let clean_devshell = {
      schema = devshell.schema,
      name = devshell.name,
      packages = devshell.packages,
      env = devshell.env,
      path_prepend = devshell.path_prepend,
    }
    in
    let serialized = std.serialize 'Json clean_devshell in
    let required_tool_patterns = [
      "-mantle-",
      "-nickel-",
      "-nushell-",
      "-jq-",
      "-git-",
      "-curl-",
      "-direnv-",
      "-openssh-",
    ]
    in
    [
      # Positive: root zero-Nix <13ms mantle-devshell.ncl satisfies DevShellV1Contract
      onix.testing.assert_ok (validate_devshell clean_devshell),
      clean_devshell.schema == "mantle.devshell.v1",
      clean_devshell.name == "onix-core",
      std.array.length clean_devshell.packages >= 8,
      clean_devshell.packages |> std.array.all (fun p => std.string.is_match "^/mantle/store/[A-Za-z0-9._+-]+$" p),
      !(std.string.contains "/nix/store" serialized),
      required_tool_patterns
        |> std.array.all (fun pat => clean_devshell.packages |> std.array.any (fun p => std.string.contains pat p)),
      clean_devshell.env.ONIX_DEVSHELL == "onix-core",
      clean_devshell.env.ONIX_DEVSHELL_SCHEMA == "mantle.devshell.v1",
      clean_devshell.env.ONIX_ZERO_NIX == "1",
      clean_devshell.env.ONIXOS_EVALUATOR == "mantle",
      clean_devshell.path_prepend == [],

      # Negative: DevShellV1Contract fails closed on schema drift, unknown fields, traversal, forbidden env, and secrets
      onix.testing.assert_error_contains
        (validate_devshell (clean_devshell & { schema | force = "mantle.devshell.v2" }))
        "schema",
      onix.testing.assert_error_contains
        (validate_devshell (clean_devshell & { unknown_field = true }))
        "unknown field",
      onix.testing.assert_error_contains
        (validate_devshell (clean_devshell & { name | force = "../evil" }))
        "invalid name",
      onix.testing.assert_error_contains
        (validate_devshell (clean_devshell & { packages | force = ["/usr/bin/bash"] }))
        "packages must be clean",
      onix.testing.assert_error_contains
        (validate_devshell (clean_devshell & { packages | force = ["/mantle/store/a/../b"] }))
        "packages must be clean",
      onix.testing.assert_error_contains
        (validate_devshell (clean_devshell & { path_prepend | force = ["/usr/bin:/bin"] }))
        "path_prepend",
      onix.testing.assert_error_contains
        (validate_devshell (clean_devshell & { path_prepend | force = ["/opt/../etc"] }))
        "path_prepend",
      onix.testing.assert_error_contains
        (validate_devshell (clean_devshell & { env | force = { LD_PRELOAD = "/tmp/evil.so" } }))
        "forbidden env var",
      onix.testing.assert_error_contains
        (validate_devshell (clean_devshell & { env | force = { PATH = "/tmp" } }))
        "forbidden env var",
      onix.testing.assert_error_contains
        (validate_devshell (clean_devshell & { env | force = { ASPEN_VAULT_IROH_ADDR = "iroh://x" } }))
        "forbidden env var",
      onix.testing.assert_error_contains
        (validate_devshell (clean_devshell & { env | force = { TOKEN = "ghp_1234567890abcdef" } }))
        "secret-bearing",
      onix.testing.assert_error_contains
        (validate_devshell (clean_devshell & { unset = ["LD_PRELOAD"] }))
        "unset entries",
    ]
    |> std.test.assert_all
  in
  {
    credentials = credentials_tests,
    mantle_devshell_contract = mantle_devshell_contract_tests,
    binfmt_origin_bpf_wiring = binfmt_origin_bpf_wiring_tests,
    noble_runtime_wave35_wiring = noble_runtime_wave35_wiring_tests,
    headless_self_healing_watchdog = headless_self_healing_watchdog_tests,
    credential_source_adt = credential_source_adt_tests,
    ordered_map = ordered_map_tests,
    socket_mode = socket_mode_tests,
    host_vault_wiring = host_vault_wiring_tests,
    ha_fleet_wiring = ha_fleet_wiring_tests,
    fleet_rising_tide_dag = fleet_rising_tide_dag_tests,
    mantle_active_fleet_wiring = mantle_active_fleet_wiring_tests,
    mantle_ratchet_scheduler_wiring = mantle_ratchet_scheduler_wiring_tests,
    mantle_ca_plane_convergence = mantle_ca_plane_convergence_tests,
    fleet_all_8_ca_store_compile_time_ratchet = fleet_all_8_ca_store_compile_time_ratchet_tests,
    boot_bless_grub_dir_parity = boot_bless_grub_dir_parity_tests,
    activation_safe_timeout_and_burst = activation_safe_timeout_and_burst_tests,
    raft_voter_topology_contract = raft_voter_topology_contract_tests,
    p2p_builder_pool_host_wiring = p2p_builder_pool_host_wiring_tests,
    swarm_worker_toolchain = swarm_worker_toolchain_tests,
    aspen3_desktop_stack = aspen3_desktop_stack_tests,
    mantle_home_suite = (import "tests-mantle-home.ncl") onix,
    onix_desktop_suite = (import "tests-onix-desktop.ncl") onix,
    wrappers_suite = (import "tests-wrappers.ncl") onix,
    mantlepkgs_suite = (import "tests-mantlepkgs.ncl") onix,
    llm_agents_mantle_recipes = llm_agents_mantle_recipes_tests,
    mantle_devshell_fleet = mantle_devshell_fleet_tests,
    mantle_fleet_mesh = mantle_fleet_mesh_tests,
    britton_desktop_p0_stack = britton_desktop_p0_stack_tests,
    britton_desktop_p0_p1_stack = britton_desktop_p0_p1_stack_tests,
    aspen1_catalog_lock = aspen1_catalog_lock_tests,
    aspen1_catalog_lock_json_export = aspen1_catalog_lock_json_export_tests,
    aspen2_catalog_lock = aspen2_catalog_lock_tests,
    aspen2_catalog_lock_json_export = aspen2_catalog_lock_json_export_tests,
    aspen3_catalog_lock = aspen3_catalog_lock_tests,
    britton_desktop_catalog_lock = britton_desktop_catalog_lock_tests,
    britton_mac_pro_catalog_lock = britton_mac_pro_catalog_lock_tests,
    britton_mac_pro_aurora_four_layer_contract = britton_mac_pro_aurora_four_layer_contract_tests,
    five_host_fleet_parity = five_host_fleet_parity_tests,
    aspen_liquid_compute_wiring = aspen_liquid_compute_wiring_tests,
    host_user_contract = host_user_contract_tests,
    nix_elimination_ratchet = nix_elimination_ratchet_data.passed,
    nix_elimination_ratchet_metrics = nix_elimination_ratchet_data.metrics,
    services = tested_services |> std.array.map (fun module => module.tests),
    instances = std.record.fields inventory.instances,
    host_instances = aspen2_host_instance_names,
    aspen1_host_instances = aspen1_host_instance_names,
    aspen3_host_instances = aspen3_host_instance_names,
    britton_desktop_host_instances = britton_desktop_host_instance_names,
    britton_mac_pro_host_instances = britton_mac_pro_host_instance_names,
    aspen1_credential_audit = aspen1_audit,
    aspen2_credential_audit = aspen2_audit,
    aspen3_credential_audit = aspen3_audit,
    britton_desktop_credential_audit = britton_desktop_audit,
    britton_mac_pro_credential_audit = britton_mac_pro_audit,
  }
