# Personal Rex terminal server on OnixOS systemd-host, exposed over host
# Tailscale Serve (:7443) with declarative fleet `rex hosts` seeding.
# NixOS uses modules/rex/nixos.nix with the same runtime contract.
fun onix =>
  ({
    interface = {
      manifest = {
        name = "onix-core/rex",
        description = "Personal Rex terminal server exposed over host Tailscale Serve (:7443) with fleet hosts seeding.",
        categories = ["terminal", "remote", "tailscale"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS uses modules/rex/nixos.nix; this module emits the matching systemd-host user and system units.",
          },
        ],
      },
      packages = ["bash", "coreutils", "jq", "rex", "tailscale"],
      roles.host = {
        settings = {
          user | String | default = "brittonr",
          tailscale_serve_port | Number | default = 7443,
          peer_hosts
            | { _ : String }
            | default
            = {
              aspen1 = "https://aspen1.bison-tailor.ts.net:7443",
              aspen3 = "https://aspen3-1.bison-tailor.ts.net:7443",
              britton-air = "https://brittonrs-macbook-air.bison-tailor.ts.net:7443",
              britton-desktop = "https://britton-desktop.bison-tailor.ts.net:7443",
              instantfill-vm = "https://instantfill-vm.bison-tailor.ts.net",
            },
        },
      },
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings in
      let port_str = std.to_string cfg.tailscale_serve_port in
      let serve_path =
        [p.tailscale, p.jq, p.coreutils]
        |> std.array.map (fun pkg => "%{pkg}/bin")
        |> std.string.join ":"
      in
      let seed_path =
        [p.rex, p.jq, p.coreutils]
        |> std.array.map (fun pkg => "%{pkg}/bin")
        |> std.string.join ":"
      in
      let seed_calls =
        cfg.peer_hosts
        |> std.record.fields
        |> std.array.map (fun label =>
          let endpoint = cfg.peer_hosts."%{label}" in
          "seed_host '%{label}' '%{endpoint}'"
        )
        |> std.string.join "\n"
      in
      let serve_script =
        m%"
          #!%{p.bash}/bin/bash
          set -euo pipefail
          export PATH="%{serve_path}"
          uid="$(id -u '%{cfg.user}')"
          for _ in $(seq 1 30); do
            if tailscale status --peers=false --json 2>/dev/null | jq -e '.BackendState == "Running"' >/dev/null 2>&1; then
              exec tailscale serve --bg --https=%{port_str} "unix:/run/user/${uid}/rex/tailnet.sock"
            fi
            sleep 1
          done
          echo "rex-tailscale-serve: tailscale is not running after 30s" >&2
          exit 1
        "%
      in
      let seed_script =
        m%"
          #!%{p.bash}/bin/bash
          set -euo pipefail
          export PATH="%{seed_path}"
          hosts_json=""
          for _ in $(seq 1 10); do
            if hosts_json="$(rex --autostart=false --timeout 3s hosts list --json 2>/dev/null)"; then
              break
            fi
            sleep 1
          done
          if [ -z "$hosts_json" ]; then
            echo "rex-hosts-seed: rex hosts list did not succeed within 10s" >&2
            exit 1
          fi
          seed_host() {
            local label="$1"
            local endpoint="$2"
            if printf '%s\n' "$hosts_json" | jq -e --arg label "$label" '
              any(((.hosts // [])[] | (.host // .)); (.label // "" | ascii_downcase) == ($label | ascii_downcase))
            ' >/dev/null; then
              if ! printf '%s\n' "$hosts_json" | jq -e --arg label "$label" --arg ep "$endpoint" '
                any(((.hosts // [])[] | (.host // .));
                  ((.label // "" | ascii_downcase) == ($label | ascii_downcase))
                  and (((.endpoints // []) | index($ep)) != null)
                )
              ' >/dev/null; then
                local -a edit_args=(--endpoint "$endpoint")
                local existing
                while IFS= read -r existing; do
                  if [ -n "$existing" ] && [ "$existing" != "$endpoint" ]; then
                    edit_args+=(--endpoint "$existing")
                  fi
                done < <(printf '%s\n' "$hosts_json" | jq -r --arg label "$label" '
                  ((.hosts // [])[] | (.host // .))
                  | select((.label // "" | ascii_downcase) == ($label | ascii_downcase))
                  | (.endpoints // [])[]
                ')
                rex --autostart=false --timeout 5s hosts edit "$label" "${edit_args[@]}"
              fi
            else
              rex --autostart=false --timeout 5s hosts add "$label" "$endpoint"
            fi
          }
          %{seed_calls}
        "%
      in
      {
        output.host = {
          packages = [p.rex],
          files = {
            "rex/tailscale-serve.sh" = {
              text = serve_script,
              mode = "0755",
            },
            "rex/hosts-seed.sh" = {
              text = seed_script,
              mode = "0755",
            },
          },
          units."rex-tailscale-serve.service" = {
            sections = {
              Unit = {
                Description = "Expose personal Rex server via host Tailscale Serve (:%{port_str})",
                After = ["tailscaled.service", "network-online.target"],
                Wants = ["tailscaled.service", "network-online.target"],
              },
              Service = {
                Type = "oneshot",
                RemainAfterExit = "yes",
                ExecStart = "%{p.bash}/bin/bash /etc/rex/tailscale-serve.sh",
                Restart = "on-failure",
                RestartSec = "10s",
              },
            },
            wanted_by = ["multi-user.target"],
          },
          user_units = {
            "rex.service" = {
              sections = {
                Unit = {
                  Description = "Rex personal terminal server",
                  ConditionUser = cfg.user,
                },
                Service = {
                  Type = "notify",
                  Environment = [
                    "PATH=/etc/profiles/per-user/%u/bin:/run/current-system/sw/bin",
                    "REX_TERM=xterm-256color",
                    "GODEBUG=",
                    "REX_CGROUP_DELEGATED=1",
                  ],
                  ExecStart = "%{p.rex}/bin/rex server run --extra-listen tailnet-serve://%t/rex/tailnet.sock",
                  Restart = "on-failure",
                  RestartSec = "5s",
                  KillMode = "mixed",
                  OOMPolicy = "continue",
                  Delegate = "yes",
                  DelegateSubgroup = "server",
                },
              },
              wanted_by = ["default.target"],
            },
            "rex-hosts-seed.service" = {
              sections = {
                Unit = {
                  Description = "Seed personal Rex fleet hosts into rex hosts",
                  ConditionUser = cfg.user,
                  After = ["rex.service", "network-online.target"],
                },
                Service = {
                  Type = "oneshot",
                  ExecStart = "%{p.bash}/bin/bash /etc/rex/hosts-seed.sh",
                },
              },
              wanted_by = ["default.target"],
            },
          },
        },
      },

    tests | not_exported =
      let sample =
        (
          impl (
            onix.testing.mock_args {
              service = "rex",
              role_name = 'host,
              instance_name = "rex",
              settings = {
                user = "brittonr",
                tailscale_serve_port = 7443,
                peer_hosts = {
                  aspen1 = "https://aspen1.bison-tailor.ts.net:7443",
                  aspen3 = "https://aspen3-1.bison-tailor.ts.net:7443",
                  britton-air = "https://brittonrs-macbook-air.bison-tailor.ts.net:7443",
                  britton-desktop = "https://britton-desktop.bison-tailor.ts.net:7443",
                },
              },
              packages = {
                bash = "/nix/store/bash-pkg",
                coreutils = "/nix/store/coreutils-pkg",
                jq = "/nix/store/jq-pkg",
                rex = "/nix/store/rex-pkg",
                tailscale = "/nix/store/tailscale-pkg",
              },
            }
          )
        ).output.host
      in
      [
        sample.packages == ["/nix/store/rex-pkg"],
        std.string.contains "--extra-listen tailnet-serve://%t/rex/tailnet.sock" sample.user_units."rex.service".sections.Service.ExecStart,
        sample.user_units."rex.service".sections.Unit.ConditionUser == "brittonr",
        sample.user_units."rex.service".wanted_by == ["default.target"],
        std.string.contains "--https=7443" sample.files."rex/tailscale-serve.sh".text,
        std.string.contains "https://aspen3-1.bison-tailor.ts.net:7443" sample.files."rex/hosts-seed.sh".text,
        std.string.contains "https://brittonrs-macbook-air.bison-tailor.ts.net:7443" sample.files."rex/hosts-seed.sh".text,
        sample.units."rex-tailscale-serve.service".wanted_by == ["multi-user.target"],
        sample.user_units."rex-hosts-seed.service".wanted_by == ["default.target"],
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
