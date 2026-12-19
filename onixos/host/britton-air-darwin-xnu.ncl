# Native `aarch64-darwin` (`class = 'onixos`, `substrate = 'darwin_xnu`) trial
# host compilation for `britton-air` (Apple Silicon MacBook Air).
#
# Coexists cleanly with legacy `machines/britton-air/configuration.nix`
# (`class = 'darwin` / `nix-darwin` via `mkFlake`) without modifying any
# `nix-darwin` defaults. Lowers unmodified kernel-neutral `ServiceIR` +
# `CapabilityContract` + `NetworkPolicyIR` into:
#   - Apple `launchd` XML plists (`Library/LaunchDaemons/com.onix.*.plist`)
#   - Default-deny Apple Seatbelt `.sb` sandbox profiles (`opt/onix/seatbelt/*.sb`)
#   - Canonical `pf` firewall anchor (`private/etc/pf.anchors/com.onix.firewall`)
#   - Mantle Merkle Generation Tree (`generation.manifest.json`, zero `/nix/store`,
#     zero `/bin/sh`, zero systemd)
#
# Evaluate with:
#   nickel export --format json onixos/host/britton-air-darwin-xnu.ncl
fun onix =>
  let core = (import "../../inventory/core/machines.ncl").machines."britton-air" in
  let cas_digest = "abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789" in
  let creds_digest = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" in

  let darwin_target =
    {
      arch = 'Aarch64,
      kernel = 'Darwin,
      abi = 'Darwin,
      exe_format = 'MachO64,
      store_addressing = 'MantleOnly,
      store_prefix = "/opt/onix/store",
    } | onix.TargetProfile
  in

  let britton_air_machine =
    {
      name = core.name,
      system = core.system,
      class = 'onixos,
      kernel = 'darwin_xnu,
      target_profile = darwin_target,
      addresses = {
        lan = core.addresses.lan,
      },
      deploy = {
        targetHost = core.deploy.targetHost,
      },
      tags = ["cas-edge", "vault-consumer"],
      onixos = {
        substrate = 'darwin_xnu,
        runtime = 'darwin_xnu_host,
      },
    } | onix.Machine
  in

  let mantle_cas_ir =
    onix.compile_service_ir {
      name = "mantle-cas-http",
      description = "Mantle P2P Iroh QUIC + local HTTP CAS cache on britton-air",
      exec = {
        kind = 'MantleBlake3,
        uri = "mantle://blake3/%{cas_digest}",
        name = "mantle-cas-http",
        subpath = "bin/mantle-cas-http",
      },
      args = ["--listen", "127.0.0.1:7781", "--vault-socket", "/opt/onix/run/creds/agent.sock"],
      env = {
        RUST_LOG = "info",
        ONIX_HOST = "britton-air",
      },
      working_dir = "/opt/onix/var/lib/mantle-cas",
      restart_policy = 'OnFailure,
      readiness_probe = {
        kind = 'HttpGet,
        port = 7781,
        path = "/healthz",
      },
      sockets = [
        {
          name = "mantle-cas-http",
          kind = 'Tcp,
          address = "127.0.0.1:7781",
        },
      ],
      dependencies = ["onix-creds-agent"],
      credentials = [
        {
          name = "cas-iroh-key",
          artifact = "mantle-cas-britton-air",
          file = "iroh-secret.key",
          expose_as = "cas-iroh-key",
          env = "MANTLE_IROH_KEY_FILE",
          delivery = 'FileDescriptor,
          lifecycle_phase = 'Runtime,
        },
      ],
      capabilities = {
        net = {
          allow_loopback = true,
          inbound_ports = [7781],
          outbound = 'MeshOnly,
          mesh_only = true,
        },
        fs = {
          read_only_paths = ["/opt/onix/etc/mantle-cas"],
          read_write_paths = ["/opt/onix/var/lib/mantle-cas"],
          ephemeral_scratch = true,
        },
        ipc = {
          channels = ["aspen-vault", "onix-creds-agent"],
        },
        memory = {
          max_mib = 512,
        },
        devices = [],
        privilege = 'Unprivileged,
        isolation = 'Sandbox,
        degrade_policy = 'FailClosed,
      },
    }
  in

  let creds_agent_ir =
    onix.compile_service_ir {
      name = "onix-creds-agent",
      description = "Zero-disk Aspen Vault credential agent on britton-air (safe peer_cred + /onix/secrets/1)",
      exec = {
        kind = 'MantleBlake3,
        uri = "mantle://blake3/%{creds_digest}",
        name = "onix-creds-agent",
        subpath = "bin/onix-creds-agent",
      },
      args = [
        "--socket",
        "/opt/onix/run/creds/agent.sock",
        "--vault-endpoint",
        "iroh://1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94@192.168.1.239:8444",
      ],
      env = {
        RUST_LOG = "info",
        ONIX_HOST = "britton-air",
      },
      working_dir = "/opt/onix/var/lib/onix-creds-agent",
      restart_policy = 'Always,
      readiness_probe = {
        kind = 'UnixSocket,
        path = "/opt/onix/run/creds/agent.sock",
      },
      sockets = [
        {
          name = "onix-creds-socket",
          kind = 'UnixStream,
          address = "/opt/onix/run/creds/agent.sock",
        },
      ],
      dependencies = [],
      credentials = [],
      capabilities = {
        net = {
          allow_loopback = true,
          inbound_ports = [],
          outbound = 'MeshOnly,
          mesh_only = true,
        },
        fs = {
          read_only_paths = ["/opt/onix/etc/onix-creds-agent"],
          read_write_paths = ["/opt/onix/var/lib/onix-creds-agent", "/opt/onix/run/creds"],
          ephemeral_scratch = true,
        },
        ipc = {
          channels = ["aspen-vault"],
        },
        memory = {
          max_mib = 128,
        },
        devices = [],
        privilege = 'Unprivileged,
        isolation = 'Sandbox,
        degrade_policy = 'FailClosed,
      },
    }
  in

  let britton_air_network_policy = {
    default_ingress_policy = 'Drop,
    default_egress_policy = 'Allow,
    allow_loopback = true,
    rules = [
      {
        name = "allow-mantle-cas-lan-quic",
        direction = 'Ingress,
        protocol = 'Udp,
        action = 'Allow,
        ports = [7781],
        cidrs = ["192.168.1.0/24", "100.64.0.0/10"],
      },
    ],
  }
  in

  let lowered =
    onix.darwin_xnu.lower_darwin_xnu_host {
      target_profile = britton_air_machine.target_profile,
      services = [creds_agent_ir, mantle_cas_ir],
      network_policy = britton_air_network_policy,
    }
  in

  {
    schema_version = 1,
    host = britton_air_machine.name,
    system = britton_air_machine.system,
    substrate = "darwin_xnu",
    target_profile = britton_air_machine.target_profile,
    pf_anchor_name = lowered.pf_anchor.anchor_name,
    service_labels = lowered.services |> std.array.map (fun s => s.label),
    generation = lowered.generation,
  }
