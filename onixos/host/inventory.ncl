# OnixOS systemd-host inventory: aspen2 as an OnixOS host (onixos.runtime =
# 'systemd_host) whose generation Mantle builds from pinned nixpkgs binaries.
#
# onixos/inventory.ncl keeps aspen2 a NixOS machine until its physical cutover; this
# inventory declares the same machine as an OnixOS host running the services it
# keeps. Dropped by decision: the Nix roles (nix-daemon, niks3, the gRPC build farm,
# the Nix signing key, fast-nix-gc, Nix CLI tools), the desktop stack (Xorg, LightDM,
# PipeWire, accounts-daemon) and heavy GUI/dev tools (Ghidra, KiCad, Emacs pgtk, ImHex,
# radare2, warp-terminal and similar).
#
#   onix build aspen2 --inventory onixos/host/inventory.ncl --lib <onixos>/lib \
#     --services <onixos>/modules --services onixos/services --json
fun onix =>
  let core = (import "../../inventory/core/machines.ncl").machines.aspen2 in
  # Dropped-role tags and initrd-ssh's NixOS tag: the latter is replaced by
  # the native recovery instance in host/instances.ncl, not removed as a feature.
  let dropped_tags = ["boot-partition-gc", "minimal-docs", "remote-builders", "initrd-ssh"] in
  # The shared instance files select machines by tag (including the class-like
  # tag nixos); here every kept role is placed on aspen2 by name instead.
  let on_aspen2 = fun instances =>
    instances
    |> std.record.map (fun _instance definition =>
      std.record.update
        "roles"
        (
          definition.roles
          |> std.record.map (fun _role placement =>
            (std.record.remove "tags" placement) & { machines = ["aspen2"] }
          )
        )
        definition
    )
  in
  # This inventory declares one machine: a role that also names other machines is
  # narrowed to aspen2, and one that names none of them is dropped. Tags stay, so
  # tag-placed roles still reach aspen2.
  let only_aspen2 = fun instances =>
    instances
    |> std.record.map (fun _instance definition =>
      let roles =
        definition.roles
        |> std.record.map (fun _role placement =>
          if !(std.record.has_field "machines" placement) then
            placement
          else if std.typeof placement.machines == 'Record then
            let machines =
              placement.machines
              |> std.record.fields
              |> std.array.filter (fun machine => machine == "aspen2")
              |> std.array.map (fun machine => { field = machine, value = placement.machines."%{machine}" })
              |> std.record.from_array
            in
            if machines == {} then
              std.record.remove "machines" placement
            else
              std.record.update "machines" machines placement
          else
            let machines = placement.machines |> std.array.filter (fun machine => machine == "aspen2") in
            if machines == [] then
              std.record.remove "machines" placement
            else
              std.record.update "machines" machines placement
        )
        |> std.record.filter (fun _role placement =>
          std.record.has_field "machines" placement || std.record.has_field "tags" placement
        )
      in
      std.record.update "roles" roles definition
    )
  in
  # inventory/tags/common/shared-users.nix: brittonr's uid, group, shell and keys (the
  # nix-builder keys it also collects belong to the dropped build role).
  let brittonr = {
    uid = 1555,
    group = "brittonr",
    shell = "/run/current-system/sw/bin/fish",
    openssh.authorized_keys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILYzh3yIsSTOYXkJMFHBKzkakoDfonm3/RED5rqMqhIO britton@framework",
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAX7hNDY0L9JSSIP+NVTbDluJgJ9c/l9nzbuwCNkVxgr britton@cproof.ai",
      "restrict,command=\"/run/current-system/sw/bin/nu --no-config-file /etc/kiln/upload-pack.nu\" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKbntFxdADITtJJE+s8s+u8gj+to6eDVee4UK/YtD4FG kiln-fleet@britton-desktop",
    ],
  }
  in
  # Local standby Aspen Vault Authority + AF_UNIX credential broker (zero Clan vars/).
  # Post-switch boot health watchdog readiness (Wave 29): `OnixResearch/onixos`
  # `modules/onix-watchdog.ncl` (added in Wave 25 `81f16b2b`) is verified live
  # against `aspen2` via `--services <onixos@origin/main>/modules` (watching
  # `sshd.service`, `systemd-networkd.service`, `onix-creds-agent.socket`, and
  # `aspen-vault.service`). Keep the `onix-watchdog` instance out of this file
  # until `flake.lock` bumps `onix-modules` from `332bfb09` to `>= 81f16b2b`.
  let aspen2_vault_instances = {
    onixos-gc = {
      service = "onixos-gc",
      roles.host = {
        machines = ["aspen2"],
        settings = {
          schedule = "daily",
          disk_guard_interval = "*:0/15",
          keep_generations = 3,
          min_free_gb = 20,
          max_disk_used_pct = 85,
          journal_vacuum_size = "200M",
        },
      },
    },

    onixos-boot-bless = {
      service = "onixos-boot-bless",
      roles.host = {
        machines = ["aspen2"],
        settings = {
          runtime_watchdog_sec = "60s",
          reboot_watchdog_sec = "2min",
          kexec_watchdog_sec = "2min",
          required_units = ["sshd.service"],
          min_free_mb = 1024,
          critical_used_pct = 95,
          auto_rollback_on_failure = true,
          max_rollback_attempts = 1,
        },
      },
    },

    onixos-converged = {
      service = "onixos-converged",
      roles.host = {
        machines = ["aspen2"],
        settings = {
          enable = true,
          mode = "observe_only",
          fleet_manifest_path = "/etc/kiln/iroh-fleet.json",
          iroh_secret_key_path = "/var/lib/kiln-fleet/iroh-secret.key",
          authority_keys = [
            "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
          ],
          gc_lock_file = "/nix/var/onixos/gc.lock",
          watermark_file = "/var/lib/onixos-converged/watermark.json",
          pending_switch_file = "/var/lib/onixos-converged/pending-switch.json",
          quorum_policy = "peer-health-majority",
          lan_interface = "enp191s0",
          open_firewall = false,
        },
      },
    },

    # Flip enable = true + rescue_source_bin once the static onixos-rescue binary ships in closure.
    onixos-rescue-iroh = {
      service = "onixos-rescue-iroh",
      roles.host = {
        machines = ["aspen2"],
        settings = {
          enable = true,
          rescue_source_bin = "/mantle/store/zfj6fnlv8d1d0wcsfj87hwhz399hg17c-onixos-rescue-static-ea4f7410-x86_64/bin/onixos-rescue",
          bind_addr = "192.168.1.130",
          lan_interface = "enp191s0",
          open_firewall = true,
        },
      },
    },

    tern-remote = {
      service = "tern-remote",
      roles.host = {
        machines = ["aspen2"],
        settings = {
          listen_addr = "0.0.0.0:8376",
        },
      },
    },

    mantle-daemon = {
      service = "mantle-daemon",
      roles.host = {
        machines = ["aspen2"],
        settings = {
          user = "brittonr",
          group = "brittonr",
          enable_omnibin = false,
        },
      },
    },

    mantle-ratchet-scheduler = {
      service = "mantle-ratchet-scheduler",
      roles.host = {
        machines = ["aspen2"],
        settings = {
          host_role = "primary",
          schedule_interval = "15min",
          randomized_delay_sec = "15s",
        },
      },
    },

    mantle-ca-plane = {
      service = "mantle-ca-plane",
      roles.host = {
        machines = ["aspen2"],
        settings = {
          host_name = "aspen2",
          host_role = "primary",
          peer_timeout_ms = 1500,
          sync_interval = "5min",
          randomized_delay_sec = "10s",
          ca_backed_state_dirs = [
            "/etc/prometheus",
            "/etc/grafana",
            "/var/lib/hermes-a2a-worker",
            "/var/lib/mantle-ratchet",
          ],
          ca_model_assets = [
            {
              name = "qwen38-flash-next",
              source_path = "/var/lib/llamacpp-server-qwen38-flash-next-aspen2/models",
              chunk_bytes = 4194304,
              root_name = "model-assets-root",
            },
          ],
        },
      },
    },

    aspen-vault = {
      service = "aspen-vault",
      roles.host = {
        machines = ["aspen2"],
        settings = {
          # Standalone minimal-TCB 5-node HA replicated + peer-Shamir aspen-vault (wave72 ad3d7e728), graduated into /mantle/store.
          aspen_vault_bin = "/mantle/store/ymw27zs6xxfg9k7wwwx2rjjz5ll2vp6f-aspen-vault-0.1.0-ad3d7e728/bin/aspen-vault",
          listen_addr = "127.0.0.1:8443",
          state_dir = "/var/lib/aspen-vault",
          # Use JSON-serializable `kek_file` at the inventory boundary so
          # `onix build` (`inventory_json_view` / `nickel export`) succeeds;
          # `aspen-vault.ncl` lifts this into the `'LocalFile` CredentialSource ADT.
          kek_file = "/var/lib/aspen-vault/kek.key",
          # Canonical host Ed25519 identity loaded read-only via systemd LoadCredential=
          # (matches iroh-fleet kiln_endpoint_id; multiplexed by /onix/vault/1 & /onix/secrets/1 ALPNs).
          iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
          self_endpoint_id = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa",
          iroh_listen = "192.168.1.130:8444",
          lan_interface = "enp191s0",
          replication_enable = true,
          kek_peer_quorum = 3,
          replication_peers = [
            {
              host = "britton-desktop",
              lan_ipv4 = "192.168.1.252",
              endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
              vault_port = 8444,
            },
            {
              host = "aspen1",
              lan_ipv4 = "192.168.1.239",
              endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
              vault_port = 8444,
            },
            {
              host = "aspen3",
              lan_ipv4 = "192.168.1.132",
              endpoint_id = "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b",
              vault_port = 8444,
            },
            {
              host = "britton-mac-pro",
              lan_ipv4 = "192.168.1.52",
              endpoint_id = "9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846",
              vault_port = 8444,
            },
          ],
        },
      },
    },

    onix-creds-agent = {
      service = "onix-creds-agent",
      roles.host = {
        machines = ["aspen2"],
        settings = {
          machine_name = "aspen2",
          # Safe zero-Tailscale cutover order: direct-LAN aspen1 HTTP first until
          # Track 1 catalog replication lands & parity is verified, then local
          # loopback standby, followed by pre-wired direct-LAN Iroh peers.
          vault_endpoints = [
            "http://192.168.1.239:8443",
            "http://127.0.0.1:8443",
            "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@192.168.1.252:8444",
            "iroh://1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94@192.168.1.239:8444",
            "iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@192.168.1.132:8444",
            "iroh://9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846@192.168.1.52:8444",
          ],
          sealing_key_file = "/var/lib/onix-creds-agent/sealing.key",
          iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
          mappings_map = {
            borgbackup_repokey = {
              unit = "borgbackup-job-aspen1.service",
              credential_name = "borgbackup.repokey",
              scope = "machine:aspen2",
              artifact = "borgbackup",
              file = "borgbackup.repokey",
            },
            borgbackup_ssh = {
              unit = "borgbackup-job-aspen1.service",
              credential_name = "borgbackup.ssh",
              scope = "machine:aspen2",
              artifact = "borgbackup",
              file = "borgbackup.ssh",
            },
            grafana_admin_password = {
              unit = "grafana.service",
              credential_name = "admin_password",
              scope = "machine:aspen2",
              artifact = "grafana",
              file = "admin_password",
            },
            grafana_secret_key = {
              unit = "grafana.service",
              credential_name = "secret_key",
              scope = "machine:aspen2",
              artifact = "grafana",
              file = "secret_key",
            },
            kiln_fleet_iroh_key = {
              unit = "kiln-fleet-status-reporter.service",
              credential_name = "iroh-key",
              scope = "machine:aspen2",
              artifact = "kiln-fleet",
              file = "iroh-secret.key",
            },
            mesh_llm_invite_aspen1 = {
              unit = "mesh-llm-mesh-llm-private-inference.service",
              credential_name = "invite-aspen1",
              scope = "shared",
              artifact = "mesh-llm-mesh-llm-private-inference-invites",
              file = "aspen1",
            },
            mesh_llm_invite_aspen3 = {
              unit = "mesh-llm-mesh-llm-private-inference.service",
              credential_name = "invite-aspen3",
              scope = "shared",
              artifact = "mesh-llm-mesh-llm-private-inference-invites",
              file = "aspen3",
            },
            mesh_llm_invite_britton_desktop = {
              unit = "mesh-llm-mesh-llm-private-inference.service",
              credential_name = "invite-britton-desktop",
              scope = "shared",
              artifact = "mesh-llm-mesh-llm-private-inference-invites",
              file = "britton-desktop",
            },
            tailscale_auth_key = {
              unit = "tailscaled-autoconnect.service",
              credential_name = "tailscale-auth-key",
              scope = "shared",
              artifact = "tailscale-br-tailnet",
              file = "auth_key",
            },
            user_password_brittonr = {
              unit = "user-password-brittonr.service",
              credential_name = "user-password-hash",
              scope = "machine:aspen2",
              artifact = "user-password-brittonr",
              file = "user-password-hash",
            },
          },
        },
      },
    },
  }
  in
  {
    machines
      | { _ : onix.Machine }
      | onix.NameMatchesKey
      = {
        aspen2 = {
          name = "aspen2",
          system = core.system,
          class = 'onixos,
          tags = core.tags |> std.array.filter (fun tag => !(std.array.elem tag dropped_tags)),
          addresses.lan = core.addresses.lan,
          deploy.targetHost = core.deploy.targetHost,
          age_public_key = (std.array.first (import "../../sops/machines/aspen2/key.json")).publickey,
          onixos = {
            runtime = 'systemd_host,
            host = {
              package_index = "aspen2-packages.json",
              # Single-source Clan vars/ readiness (Wave 17): all aspen2/shared
              # artifacts are verified present in ../../vars with valid SOPS age
              # envelopes for aspen2. Keep "../secrets" until flake.lock bumps
              # onix-modules/onix CLI to >= 530a7a95 (which adds Auto/clan_vars
              # resolution), then flip to secrets_dir = "../../vars" (and
              # optional secrets_layout = 'clan_vars) and prune onixos/secrets/.
              secrets_dir = "../secrets",
            },
          },
        },
      },

    instances
      | { _ : onix.Instance }
      =
        # These roles use the class tag "nixos", which an OnixOS host does not
        # carry. Place the kept roles on aspen2 by name instead.
        on_aspen2 (
          (import "../instances/users.ncl")
          & (import "../instances/sshd.ncl")
          & (import "../instances/tailscale.ncl")
          & (import "../instances/berkeley-mono-font.ncl")
        )
        & only_aspen2 (
          (import "../instances/arxiv-corpus.ncl")
          & (import "../instances/borgbackup.ncl")
          & (import "../instances/grafana.ncl")
          & (import "../instances/home-manager-profiles.ncl")
          & (import "../instances/homepage-dashboard.ncl")
          & (import "../instances/laya.ncl")
          & (import "../instances/loki.ncl")
          & (import "../instances/mesh-llm.ncl")
          & (import "../instances/prometheus.ncl")
          & (import "../instances/music-assistant.ncl")
        )
        & {
          user-brittonr.roles.default.settings = brittonr & { credentials_mode = 'socket },
          br-tailnet.roles.peer.settings.credentials_mode = 'socket,
          mesh-llm-private-inference.roles.default.machines.aspen2.settings.credentials_mode = 'socket,
          borgbackup.roles.client.settings.credentials_mode = 'socket,
          grafana.roles.server.settings.credentials_mode = 'socket,
        }
        & (import "instances.ncl")
        & aspen2_vault_instances,
  }
