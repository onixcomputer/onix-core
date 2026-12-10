# Runs service inline `tests`, validates `onixos/lib/credentials.ncl` positive
# and negative contracts, checks the inventories against the OnixOS contract,
# and runs `credentials.assert_no_dangling_credentials` across `aspen1`,
# `aspen2`, and `britton-mac-pro` full host inventories (`onixos-services` flake check).
# `onix check` evaluates only module interfaces, so these tests run here.
# Docker and zram behavior require the real replica lane;
# copied unit strings and package-name assertions do not exercise that behavior.
fun onix =>
  let credentials = import "lib/credentials.ncl" in
  let service_catalog = {
    amd-gpu-exporter = (import "services/amd-gpu-exporter.ncl") onix,
    amd-gpu-runtime = (import "services/amd-gpu-runtime.ncl") onix,
    apple-silicon-vendorfw = (import "services/apple-silicon-vendorfw.ncl") onix,
    arxiv-corpus = (import "services/arxiv-corpus.ncl") onix,
    berkeley-mono-font = (import "services/berkeley-mono-font.ncl") onix,
    borgbackup = (import "services/borgbackup.ncl") onix,
    cloudflare-tunnel = (import "services/cloudflare-tunnel.ncl") onix,
    diffusion-gemma = (import "services/diffusion-gemma.ncl") onix,
    docker = (import "services/docker.ncl") onix,
    fhs-compat = (import "services/fhs-compat.ncl") onix,
    gdrive-vault = (import "services/gdrive-vault.ncl") onix,
    grafana = (import "services/grafana.ncl") onix,
    harmonia = (import "services/harmonia.ncl") onix,
    home-manager-profiles = (import "services/home-manager-profiles.ncl") onix,
    homepage-dashboard = (import "services/homepage-dashboard.ncl") onix,
    host-common = (import "services/host-common.ncl") onix,
    host-extra = (import "services/host-extra.ncl") onix,
    host-policy = (import "services/host-policy.ncl") onix,
    host-tools = (import "services/host-tools.ncl") onix,
    initrd-ssh = (import "services/initrd-ssh.ncl") onix,
    iroh-fleet = (import "services/iroh-fleet.ncl") onix,
    kiln-fleet-agent = (import "services/kiln-fleet-agent.ncl") onix,
    kiln-fleet-cluster = (import "services/kiln-fleet-cluster.ncl") onix,
    laya = (import "services/laya.ncl") onix,
    loki = (import "services/loki.ncl") onix,
    mac-pro-mlx-serve = (import "services/mac-pro-mlx-serve.ncl") onix,
    mantle-fleet = (import "services/mantle-fleet.ncl") onix,
    matrix-synapse = (import "services/matrix-synapse.ncl") onix,
    mesh-llm = (import "services/mesh-llm.ncl") onix,
    molten-node = (import "services/molten-node.ncl") onix,
    music-assistant = (import "services/music-assistant.ncl") onix,
    niks3 = (import "services/niks3.ncl") onix,
    nix-build-farm = (import "services/nix-build-farm.ncl") onix,
    nix-builder-ssh = (import "services/nix-builder-ssh.ncl") onix,
    nix-gc = (import "services/nix-gc.ncl") onix,
    nix-signing-key = (import "services/nix-signing-key.ncl") onix,
    onix-creds-agent = (import "services/onix-creds-agent.ncl") onix,
    onixos-builder = (import "services/onixos-builder.ncl") onix,
    openssh-keys = (import "services/openssh-keys.ncl") onix,
    postgresql = (import "services/postgresql.ncl") onix,
    prometheus = (import "services/prometheus.ncl") onix,
    radicle-node = (import "services/radicle-node.ncl") onix,
    renews-iroh = (import "services/renews-iroh.ncl") onix,
    rex = (import "services/rex.ncl") onix,
    searxng = (import "services/searxng.ncl") onix,
    slurm = (import "services/slurm.ncl") onix,
    sshd = (import "services/sshd.ncl") onix,
    swarm-news = (import "services/swarm-news.ncl") onix,
    tailscale = (import "services/tailscale.ncl") onix,
    thunderbolt-link = (import "services/thunderbolt-link.ncl") onix,
    users = (import "services/users.ncl") onix,
    vaultwarden = (import "services/vaultwarden.ncl") onix,
    vllm-cluster-network = (import "services/vllm-cluster-network.ncl") onix,
    wpa-supplicant = (import "services/wpa-supplicant.ncl") onix,
    zram = (import "services/zram.ncl") onix,
  }
  in
  let tested_services = [
    service_catalog.apple-silicon-vendorfw,
    service_catalog.arxiv-corpus,
    service_catalog.berkeley-mono-font,
    service_catalog.borgbackup,
    service_catalog.cloudflare-tunnel,
    service_catalog.diffusion-gemma,
    service_catalog.gdrive-vault,
    service_catalog.grafana,
    service_catalog.harmonia,
    service_catalog.home-manager-profiles,
    service_catalog.homepage-dashboard,
    service_catalog.host-common,
    service_catalog.host-extra,
    service_catalog.iroh-fleet,
    service_catalog.kiln-fleet-agent,
    service_catalog.kiln-fleet-cluster,
    service_catalog.laya,
    service_catalog.loki,
    service_catalog.mac-pro-mlx-serve,
    service_catalog.mantle-fleet,
    service_catalog.matrix-synapse,
    service_catalog.mesh-llm,
    service_catalog.molten-node,
    service_catalog.niks3,
    service_catalog.nix-build-farm,
    service_catalog.nix-builder-ssh,
    service_catalog.nix-gc,
    service_catalog.nix-signing-key,
    service_catalog.onix-creds-agent,
    service_catalog.onixos-builder,
    service_catalog.openssh-keys,
    service_catalog.postgresql,
    service_catalog.prometheus,
    service_catalog.radicle-node,
    service_catalog.renews-iroh,
    service_catalog.rex,
    service_catalog.searxng,
    service_catalog.slurm,
    service_catalog.sshd,
    service_catalog.swarm-news,
    service_catalog.tailscale,
    service_catalog.thunderbolt-link,
    service_catalog.users,
    service_catalog.vaultwarden,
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
  let audit_host_inventory = fun target_machine inv =>
    let machine = std.record.get target_machine inv.machines in
    let machine_tags = if std.record.has_field "tags" machine then machine.tags else [] in
    let evaluated =
      inv.instances
      |> std.record.fields
      |> std.array.sort std.string.compare
      |> std.array.flat_map (fun inst_name =>
        let inst_def = std.record.get inst_name inv.instances in
        if !(std.record.has_field inst_def.service service_catalog) then
          []
        else
          let mod = std.record.get inst_def.service service_catalog in
          let pkg_names =
            if std.record.has_field "packages" mod.interface then
              mod.interface.packages
            else
              []
          in
          let mock_pkgs =
            pkg_names
            |> std.array.map (fun pkg => {
              field = pkg,
              value = "/nix/store/00000000000000000000000000000000-%{pkg}",
            })
            |> std.record.from_array
          in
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
              [result.output]
          )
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
      passed = credentials.assert_no_dangling_credentials merged,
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
    ]
    |> std.test.assert_all
  in
  let inventory = ((import "inventory.ncl") onix) | onix.Inventory in
  # aspen2 as an OnixOS systemd host (onixos/host/inventory.ncl).
  let host_inventory = ((import "host/inventory.ncl") onix) | onix.Inventory in
  # aspen1 full production-parity OnixOS systemd host (onixos/host/aspen1-inventory.ncl).
  let aspen1_host_inventory = ((import "host/aspen1-inventory.ncl") onix) | onix.Inventory in
  # britton-mac-pro Apple Silicon M2 Ultra OnixOS systemd host (onixos/host/britton-mac-pro-inventory.ncl).
  let britton_mac_pro_host_inventory = ((import "host/britton-mac-pro-inventory.ncl") onix) | onix.Inventory in
  {
    credentials = credentials_tests,
    services = tested_services |> std.array.map (fun module => module.tests),
    instances = std.record.fields inventory.instances,
    host_instances = std.record.fields host_inventory.instances,
    aspen1_host_instances = std.record.fields aspen1_host_inventory.instances,
    britton_mac_pro_host_instances = std.record.fields britton_mac_pro_host_inventory.instances,
    aspen1_credential_audit = audit_host_inventory "aspen1" aspen1_host_inventory,
    aspen2_credential_audit = audit_host_inventory "aspen2" host_inventory,
    britton_mac_pro_credential_audit = audit_host_inventory "britton-mac-pro" britton_mac_pro_host_inventory,
  }
