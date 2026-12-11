# BorgBackup client: nightly borg job to the backup server.
#
# Port of clan-core's borgbackup service, client role (clanServices/borgbackup
# at clan-core 86d72f39), plus onix-core's modules/borgbackup-extras, which the
# Clan instance attaches to every client (extraModules). The extras' state
# folders, unmetered-network wait and exclude list are instance settings
# (onixos/instances/borgbackup.ncl).
#
# Every destination (the server, plus optional external `destinations`) gets
# services.borgbackup.jobs.<name> exactly as clan-core builds it. The
# per-machine artifact `borgbackup` (the Clan generator) holds the SSH key and
# the repokey passphrase, wired into BORG_RSH and encryption.passCommand.
#
# `state` holds the folder sets Clan collected in clan.core.state. Clan's
# backup-provider plumbing is not ported: the clan.core.state registry, its
# state-commands package, the pre/post-backup hook runners around every job
# and the borgbackup-create/list/restore helpers exist for the `clan backups`
# CLI. No onix-core state defines a backup or restore script, so on aspen2
# the hook runners were no-ops. Use borg-job-<name> and
# `systemctl start borgbackup-job-<name>` directly.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let shell_arg = fun word =>
    if std.string.is_match "^[A-Za-z0-9,._+:@%/-]+$" word then
      word
    else
      "'%{std.string.replace "'" "'\\''" word}'"
  in
  let shell_args = fun words => words |> std.array.map shell_arg |> std.string.join " " in
  let internal_rsh = "ssh -i __PATH__ -o StrictHostKeyChecking=accept-new -o IdentitiesOnly=Yes" in
  let external_rsh = "%{internal_rsh} -o PasswordAuthentication=no" in
  # Job names end up in artifact_wiring option paths, which must be Nix
  # identifiers (no dots, no leading digit).
  let job_name_pattern = "^[a-zA-Z_][a-zA-Z0-9_-]*$" in
  let JobName = std.contract.from_predicate (fun value => std.is_string value && std.string.is_match job_name_pattern value) in
  let keys_match = fun pattern =>
    std.contract.from_predicate (fun value =>
      std.is_record value
      && (std.record.fields value |> std.array.all (fun key => std.string.is_match pattern key))
    )
  in
  let DestinationNames = keys_match job_name_pattern in
  let StateNames = keys_match "^[a-zA-Z0-9_-]+$" in
  let ClientNames = keys_match "^[a-zA-Z0-9][a-zA-Z0-9._-]*$" in
  let DestinationName = std.contract.from_predicate (fun value => std.is_string value && std.string.is_match "^[a-zA-Z0-9._-]+$" value) in
  let is_absolute_path = fun v => std.is_string v && std.string.is_match "^/[^\\n\\r]*$" v in
  let is_quota_string = fun v => std.is_string v && std.string.is_match "^[0-9]+(\\.[0-9]+)?[KMGTP]?$" v in
  let QuotaString = std.contract.from_predicate is_quota_string in
  let is_clean_ssh_key = fun k =>
    std.is_string k
    && std.string.length (std.string.trim k) > 0
    && !(std.string.contains "\n" k)
    && !(std.string.contains "\r" k)
    && !(std.string.contains "\"" k)
  in
  let ClientRepo = {
    path
      | doc "Override repository directory on disk; defaults to <directory>/<client>."
      | onix.Path
      | optional,
    authorized_keys
      | doc "SSH public keys with full read/write borg serve access to this client's repository."
      | Array onix.NonEmptyString
      | default
      = [],
    authorized_keys_append_only
      | doc "SSH public keys restricted to --append-only borg serve access."
      | Array onix.NonEmptyString
      | default
      = [],
    allow_sub_repos
      | doc "Allow sub-repositories beneath the client path (uses --restrict-to-path when true, --restrict-to-repository when false)."
      | Bool
      | default
      = true,
    quota
      | doc "Optional Borg --storage-quota limit (e.g. 500G, 2T)."
      | QuotaString
      | optional,
  }
  in
  let Destination = {
    name
      | doc "Name used by borgbackup-list and its borg-job-<name> wrapper; defaults to the attribute name."
      | DestinationName
      | optional,
    repo
      | doc "Borg repository to back up to."
      | onix.NonEmptyString,
    rsh
      | doc "BORG_RSH; defaults to ssh with the borgbackup key, accept-new host keys, IdentitiesOnly and no password logins."
      | onix.NonEmptyString
      | optional,
  }
  in
  let State = {
    folders
      | doc "Folders holding this state; all of them are backed up."
      | Array onix.Path,
  }
  in
  let sorted_fields = fun record => record |> std.record.fields |> std.array.sort std.string.compare in
  let unique = fun values =>
    values
    |> std.array.fold_left (fun kept value => if std.array.elem value kept then kept else kept @ [value]) []
  in
  # modules/borgbackup-extras; NetworkManager comes from the unit PATH.
  let unmetered_network_hook =
    m%"
      # Wait for unmetered network (bounded: 30 attempts × 60s = 30 min max).
      # If network never becomes available/unmetered, skip this backup run —
      # the next timer invocation will retry.
      network_ready=false
      for _attempt in $(seq 1 30); do
        if nm-online --quiet 2>/dev/null &&
           ! nmcli --terse --fields GENERAL.METERED dev show 2>/dev/null | grep --quiet "yes"; then
          network_ready=true
          break
        fi
        echo "Waiting for unmetered network... ($_attempt/30)"
        sleep 60
      done

      if [ "$network_ready" = "false" ]; then
        echo "Timed out waiting for unmetered network after 30 minutes, skipping backup"
        exit 0
      fi
    "%
    ++ "\n"
  in
  let _validate_server_settings_impl = fun cfg =>
    let client_names = sorted_fields cfg.clients in
    let bad_client_paths =
      client_names
      |> std.array.filter (fun name =>
        let c = cfg.clients."%{name}" in
        std.record.has_field "path" c && !(is_absolute_path c.path)
      )
    in
    let keyless_clients =
      client_names
      |> std.array.filter (fun name =>
        let c = cfg.clients."%{name}" in
        std.array.length c.authorized_keys == 0 && std.array.length c.authorized_keys_append_only == 0
      )
    in
    let bad_keys =
      client_names
      |> std.array.flat_map (fun name =>
        let c = cfg.clients."%{name}" in
        (c.authorized_keys @ c.authorized_keys_append_only)
        |> std.array.filter (fun k => !(is_clean_ssh_key k))
      )
    in
    let bad_quotas =
      client_names
      |> std.array.filter (fun name =>
        let c = cfg.clients."%{name}" in
        std.record.has_field "quota" c && !(is_quota_string c.quota)
      )
    in
    if !(is_absolute_path cfg.directory) then
      'Error { message = "borgbackup server directory must be an absolute path" }
    else if !(is_absolute_path cfg.shell) || std.string.is_match "/(nologin|false)$" cfg.shell then
      'Error { message = "borgbackup server shell must be an executable login shell (not nologin/false) so OpenSSH can run forced borg serve commands" }
    else if std.array.length bad_client_paths > 0 then
      'Error { message = "borgbackup server client paths must be absolute: %{std.string.join ", " bad_client_paths}" }
    else if std.array.length keyless_clients > 0 then
      'Error { message = "borgbackup server clients require at least one authorized SSH key: %{std.string.join ", " keyless_clients}" }
    else if std.array.length bad_keys > 0 then
      'Error { message = "borgbackup server authorized SSH keys must be single-line and contain no double quotes" }
    else if std.array.length bad_quotas > 0 then
      'Error { message = "borgbackup server client quota must match <number>[KMGTP]: %{std.string.join ", " bad_quotas}" }
    else
      'Ok
  in
  let mk_forced_command_key = fun borg_bin repo_dir allow_sub_repos append_only quota key =>
    let restrict_flag =
      if allow_sub_repos then
        "--restrict-to-path %{shell_arg repo_dir}"
      else
        "--restrict-to-repository %{shell_arg repo_dir}"
    in
    let append_part = if append_only then " --append-only" else "" in
    let quota_part = if quota != null then " --storage-quota %{quota}" else "" in
    "command=\"cd %{shell_arg repo_dir} && %{borg_bin} serve %{restrict_flag}%{append_part}%{quota_part}\",restrict %{std.string.trim key}"
  in
  ({
    _validate_server_settings | not_exported = _validate_server_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/borgbackup",
        description = "Nightly BorgBackup of machine state to the backup server.",
        categories = ["backup"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "nixos",
            targets = ["nixos"],
            rationale = "configures NixOS borgbackup jobs and their systemd units",
          },
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "runs the retained backup policy with placed credentials on systemd hosts",
          },
        ],
      },
      packages = ["networkmanager", "borgbackup", "openssh", "bash", "coreutils", "gnugrep", "systemd"],
      roles.client = {
        server
          | doc "Machine with the borgbackup server role (Clan: roles.server.machines); also the job name."
          | JobName,
        server_address
          | doc "Address that reaches the server (Clan server setting `address`); defaults to the server's machine name."
          | onix.NonEmptyString
          | optional,
        server_directory
          | doc "Repository root on the server (Clan server setting `directory`). The server keeps this client's repository in <server_directory>/<client> and changes into it for the client's key, so clients use borg@<server>:. and only the server role (not ported; aspen1 stays on Clan) reads this."
          | onix.Path
          | priority -5
          = "/var/lib/borgbackup",
        start_at
          | doc "When the backup runs (systemd OnCalendar)."
          | onix.NonEmptyString
          | priority -5
          = "*-*-* 01:00:00",
        destinations
          | doc "External destinations keyed by job name; a key equal to `server` replaces the server destination."
          | { _ : Destination }
          | DestinationNames
          | priority -5
          = {},
        exclude
          | doc "Paths and patterns excluded from every backup (borg --exclude-from); * is a wildcard."
          | Array String
          | priority -5
          = [],
        state
          | doc "Named folder sets to back up (the folders of Clan's clan.core.state entries). Without state there is no backup job."
          | { _ : State }
          | StateNames
          | priority -5
          = {},
        wait_for_unmetered_network
          | doc "Before each run, wait up to 30 minutes for NetworkManager to report an unmetered connection and skip the run otherwise (modules/borgbackup-extras). Needs NetworkManager."
          | Bool
          | priority -5
          = false,
        credentials_mode
          | doc "Credential delivery mode: 'artifact (Clan /run/artifacts/...) or 'socket (live onix-creds-agent AF_UNIX socket with zero Clan vars)."
          | credentials.CredentialsMode
          | default
          = 'artifact,
        credentials_socket
          | doc "AF_UNIX socket path for systemd LoadCredential= when credentials_mode == 'socket."
          | credentials.NonStoreSecretPath
          | default
          = "/run/onix-creds/socket",
      },
      roles.server = {
        address
          | doc "Address clients use to reach this BorgBackup server (Clan server setting `address`)."
          | onix.NonEmptyString
          | optional,
        directory
          | doc "Durable backup repository root directory on the server (Clan server setting `directory`)."
          | onix.Path
          | priority -5
          = "/var/lib/borg",
        user
          | doc "Static system user running forced-command borg serve sessions."
          | onix.UnixName
          | priority -5
          = "borg",
        group
          | doc "Static system group owning the repository root and per-client directories."
          | onix.UnixName
          | priority -5
          = "borg",
        shell
          | doc "Login shell for the borg account so OpenSSH can execute forced borg serve commands."
          | onix.Path
          | priority -5
          = "/run/current-system/sw/bin/bash",
        clients
          | doc "Per-client Borg repositories keyed by client machine name, each mapped to <directory>/<client> with restricted authorized_keys."
          | { _ : ClientRepo }
          | ClientNames
          | priority -5
          = {},
      },
    },

    impl = fun args =>
      let server_impl = fun server_args =>
        let cfg = server_args.settings in
        let _validated =
          _validate_server_settings_impl cfg
          |> match {
            'Ok => true,
            'Error e => std.fail_with e.message,
          }
        in
        let p = server_args.package_paths in
        let borg_bin = "%{p.borgbackup}/bin/borg" in
        let client_names = sorted_fields cfg.clients in
        let client_repo_dir = fun client_name =>
          let c = cfg.clients."%{client_name}" in
          if std.record.has_field "path" c then c.path else "%{cfg.directory}/%{client_name}"
        in
        let client_tmpfiles =
          client_names
          |> std.array.map (fun client_name =>
            "d %{client_repo_dir client_name} 0700 %{cfg.user} %{cfg.group} -"
          )
        in
        let all_forced_keys =
          client_names
          |> std.array.flat_map (fun client_name =>
            let c = cfg.clients."%{client_name}" in
            let repo_dir = client_repo_dir client_name in
            let quota = if std.record.has_field "quota" c then c.quota else null in
            let rw_keys =
              c.authorized_keys
              |> std.array.map (mk_forced_command_key borg_bin repo_dir c.allow_sub_repos false quota)
            in
            let ao_keys =
              c.authorized_keys_append_only
              |> std.array.map (mk_forced_command_key borg_bin repo_dir c.allow_sub_repos true quota)
            in
            rw_keys @ ao_keys
          )
        in
        let nixos_repos =
          client_names
          |> std.array.map (fun client_name =>
            let c = cfg.clients."%{client_name}" in
            let quota_opt = if std.record.has_field "quota" c then { quota = c.quota } else {} in
            {
              field = client_name,
              value =
                {
                  path = client_repo_dir client_name,
                  user = cfg.user,
                  group = cfg.group,
                  authorizedKeys = c.authorized_keys,
                  authorizedKeysAppendOnly = c.authorized_keys_append_only,
                  allowSubRepos = c.allow_sub_repos,
                }
                & quota_opt,
            }
          )
          |> std.record.from_array
        in
        {
          output = {
            nixos = {
              services.openssh.enable = true,
              services.borgbackup.repos = nixos_repos,
            },
            host = {
              packages = [p.borgbackup],
              shells = [cfg.shell],
              users."%{cfg.user}" = {
                group = cfg.group,
                home = cfg.directory,
                shell = cfg.shell,
                description = "BorgBackup repository server",
                authorized_keys = all_forced_keys,
              },
              groups."%{cfg.group}" = {},
              tmpfiles =
                ["d %{cfg.directory} 0750 %{cfg.user} %{cfg.group} -"]
                @ client_tmpfiles,
            },
          },
        }
      in
      if args.role_name == 'server then
        server_impl args
      else
      let cfg = args.settings in
      let is_socket = cfg.credentials_mode == 'socket in
      let server_host = if std.record.has_field "server_address" cfg then cfg.server_address else cfg.server in
      # clan-core: the server destination, then the external ones; an
      # external destination with the server's name replaces it.
      let internal =
        std.record.from_array [
          {
            field = cfg.server,
            value = { name = cfg.server, repo = "borg@%{server_host}:.", rsh = internal_rsh, wire_rsh = true },
          },
        ]
      in
      let external =
        cfg.destinations
        |> std.record.map (fun job_name dest =>
          {
            name = if std.record.has_field "name" dest then dest.name else job_name,
            repo = dest.repo,
            rsh = if std.record.has_field "rsh" dest then dest.rsh else external_rsh,
            wire_rsh = !(std.record.has_field "rsh" dest),
          }
        )
      in
      let all_destinations =
        (internal |> std.record.filter (fun job_name _dest => !(std.record.has_field job_name external)))
        & external
      in
      let job_names = sorted_fields all_destinations in
      let states =
        sorted_fields cfg.state
        |> std.array.map (fun state_name => { name = state_name, value = cfg.state."%{state_name}" })
      in
      let backup_paths = states |> std.array.flat_map (fun entry => entry.value.folders) |> unique in
      let job_config = fun job_name =>
        let dest = all_destinations."%{job_name}" in
        {
          services.borgbackup.jobs."%{job_name}" =
            {
              paths = backup_paths,
              exclude = cfg.exclude,
              repo = dest.repo,
              environment =
                { BORG_RELOCATED_REPO_ACCESS_IS_OK = "yes" }
                & (if dest.wire_rsh then {} else { BORG_RSH = dest.rsh }),
              compression = "auto,zstd",
              startAt = cfg.start_at,
              persistentTimer = true,
              encryption.mode = "repokey",
              prune.keep = { within = "1d", daily = 7, weekly = 4, monthly = 0 },
            }
            & (if cfg.wait_for_unmetered_network then { preHook = unmetered_network_hook } else {}),
          systemd.services."borgbackup-job-%{job_name}" =
            {
              # clan-core: let long backups and their hooks finish.
              serviceConfig = { TimeoutStartSec = "infinity", TimeoutStopSec = "infinity" },
            }
            & (if cfg.wait_for_unmetered_network then { path = [args.packages.networkmanager] } else {}),
        }
      in
      let wiring =
        job_names
        |> std.array.flat_map (fun job_name =>
          let dest = all_destinations."%{job_name}" in
          [
            onix.artifact_wiring {
              artifact = "borgbackup",
              file = "borgbackup.repokey",
              nixos_option = "services.borgbackup.jobs.%{job_name}.encryption.passCommand",
              value = "cat __PATH__",
            },
          ]
          @ (
            if dest.wire_rsh then
              [
                onix.artifact_wiring {
                  artifact = "borgbackup",
                  file = "borgbackup.ssh",
                  nixos_option = "services.borgbackup.jobs.%{job_name}.environment.BORG_RSH",
                  value = dest.rsh,
                },
              ]
            else
              []
          )
        )
      in
      let has_state = std.array.length states > 0 in
      let jobs = job_names |> std.array.fold_left (fun acc job_name => acc & job_config job_name) {} in
      {
        output =
          {
            nixos =
              { services.openssh.enable = true }
              & (if has_state then jobs else {}),
            artifact_wiring = if has_state && !is_socket then wiring else [],
          }
          & (
            # NixOS renders each job from services.borgbackup.jobs; a host
            # generation spells the same borg invocations, with the passphrase and
            # SSH key from /run/artifacts/borgbackup ('artifact) or onix-creds-agent.socket ('socket).
            if !has_state then
              {}
            else
              let job_host = fun job_name =>
                let dest = all_destinations."%{job_name}" in
                let p = args.package_paths in
                let prefix = "%{args.machine_name}-%{job_name}" in
                let local_repo = std.string.is_match "^(/|\\.)" dest.repo || !(std.string.contains ":" dest.repo) in
                let repokey_cred =
                  credentials.bind_credential
                    cfg.credentials_mode
                    cfg.credentials_socket
                    "borgbackup.repokey"
                    "/run/artifacts/borgbackup/borgbackup.repokey"
                in
                let ssh_cred =
                  credentials.bind_credential
                    cfg.credentials_mode
                    cfg.credentials_socket
                    "borgbackup.ssh"
                    "/run/artifacts/borgbackup/borgbackup.ssh"
                in
                let repokey_path =
                  if is_socket then
                    "%d/borgbackup.repokey"
                  else
                    "/run/artifacts/borgbackup/borgbackup.repokey"
                in
                let ssh_path =
                  if is_socket then
                    "%d/borgbackup.ssh"
                  else
                    "/run/artifacts/borgbackup/borgbackup.ssh"
                in
                let load_credentials =
                  [repokey_cred.directive]
                  @ (if dest.wire_rsh then [ssh_cred.directive] else [])
                in
                let unit_ordering =
                  credentials.socket_unit_ordering cfg.credentials_mode [] []
                in
                let environment = {
                  PATH = "%{p.borgbackup}/bin:%{p.openssh}/bin:%{p.networkmanager}/bin:%{p.coreutils}/bin:%{p.gnugrep}/bin",
                  BORG_REPO = dest.repo,
                  BORG_PASSCOMMAND = "%{p.coreutils}/bin/cat %{repokey_path}",
                  BORG_RSH = std.string.replace "__PATH__" ssh_path dest.rsh,
                  BORG_RELOCATED_REPO_ACCESS_IS_OK = "yes",
                }
                in
                let exports = environment |> std.record.to_array |> std.array.map (fun entry => "export %{entry.field}=%{shell_arg entry.value}") |> std.string.join "\n" in
                {
                  files = {
                    "borgbackup/%{job_name}.exclude".text = std.string.join "\n" cfg.exclude ++ "\n",
                    "borgbackup/%{job_name}-command.sh" = {
                      mode = "0755",
                      text = m%"
                        #!%{p.bash}/bin/bash
                        %{exports}
                        exec %{p.borgbackup}/bin/borg "$@"
                      "%,
                    },
                    "borgbackup/%{job_name}.sh".text = m%"
                        set -euo pipefail
                        %{if cfg.wait_for_unmetered_network then unmetered_network_hook else ""}
                        archive=%{shell_arg prefix}-$(date +%Y-%m-%dT%H:%M:%S)
                        if ! borg list >/dev/null; then borg init --encryption repokey; fi
                        borg create --stats --compression auto,zstd --exclude-from /etc/borgbackup/%{job_name}.exclude "::$archive.failed" %{shell_args backup_paths}
                        borg rename "::$archive.failed" "$archive"
                        borg prune --list --glob-archives %{shell_arg (prefix ++ "*")} --keep-within 1d --keep-daily 7 --keep-weekly 4 --keep-monthly 0
                        borg compact
                      "%,
                  },
                  wrappers."borg-job-%{job_name}" = { source_file = "borgbackup/%{job_name}-command.sh", setuid = false },
                  units."borgbackup-job-%{job_name}.service" = {
                    sections = {
                      Unit =
                        {
                          Description = "BorgBackup job %{job_name}",
                          RequiresMountsFor = std.string.join " " backup_paths,
                        }
                        & (if is_socket then unit_ordering else {}),
                      Service =
                        {
                          Type = "oneshot",
                          User = "root",
                          Group = "root",
                          Environment = environment |> std.record.to_array |> std.array.map (fun entry => "%{entry.field}=%{entry.value}"),
                          ExecStart = "%{p.systemd}/bin/systemd-inhibit --who=borgbackup --what=sleep --why='Scheduled backup' %{p.bash}/bin/bash /etc/borgbackup/%{job_name}.sh",
                          CPUSchedulingPolicy = "idle",
                          IOSchedulingClass = "idle",
                          PrivateTmp = "true",
                          ProtectSystem = "strict",
                          ReadWritePaths = ["/root/.config/borg", "/root/.cache/borg"] @ (if local_repo then [dest.repo] else []),
                          TimeoutStartSec = "infinity",
                          TimeoutStopSec = "infinity",
                        }
                        & (if is_socket then { LoadCredential = load_credentials } else {}),
                    },
                  },
                  units."borgbackup-job-%{job_name}.timer" = {
                    sections = {
                      Unit = {
                        Description = "BorgBackup job %{job_name} timer",
                        After = "network-online.target",
                        Wants = "network-online.target",
                      },
                      Timer = { OnCalendar = cfg.start_at, Persistent = "true" },
                    },
                    wanted_by = ["timers.target"],
                  },
                }
              in
              {
                host =
                  {
                    packages = [args.package_paths.borgbackup],
                    tmpfiles = ["d /root/.config/borg 0700 root root -", "d /root/.cache/borg 0700 root root -"],
                  }
                  & (job_names |> std.array.map job_host |> std.array.fold_left (fun acc entry => acc & entry) {}),
              }
          )
          & (
            if is_socket then
              {}
            else
              onix.artifact_declaration {
                name = "borgbackup",
                files = {
                  "borgbackup.ssh" = onix.artifact_file {},
                  "borgbackup.ssh.pub" = onix.artifact_file { secret = false },
                  "borgbackup.repokey" = onix.artifact_file {},
                },
                # Needs ssh-keygen and xkcdpass on PATH (Clan runtimeInputs).
                generator_script = m%"
                  ssh-keygen -t ed25519 -N "" -C "" -f "$out"/borgbackup.ssh
                  xkcdpass -n 6 -d - > "$out"/borgbackup.repokey
                "%,
                description = "BorgBackup SSH key and repository passphrase for %{args.machine_name}",
              }
          ),
      },

    tests | not_exported =
      let client = interface.roles.client in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "borgbackup",
              role_name = 'client,
              instance_name = "borgbackup",
              machine_name = "aspen2",
              settings = client & { server = "aspen1" } & overrides,
              packages = {
                networkmanager = "networkmanager-pkg",
                borgbackup = "/nix/store/00000000000000000000000000000000-borgbackup",
                openssh = "/nix/store/00000000000000000000000000000000-openssh",
                bash = "/nix/store/00000000000000000000000000000000-bash",
                coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
                gnugrep = "/nix/store/00000000000000000000000000000000-gnugrep",
                systemd = "/nix/store/00000000000000000000000000000000-systemd",
              },
            }
          )
        ).output
      in
      # The aspen2 instance: borgbackup-extras' state folders and excludes.
      let extras = {
        state = {
          networkmanager.folders = ["/etc/NetworkManager"],
          system.folders = ["/home", "/var", "/root"],
        },
        exclude = ["*.pyc", "/var/log"],
      }
      in
      let art_out = run extras in
      let sock_out = run (extras & { credentials_mode = 'socket }) in
      let sock_custom_out = run (extras & { credentials_mode = 'socket, credentials_socket = "/run/custom-creds/agent.sock" }) in
      let sock_unit = sock_out.host.units."borgbackup-job-aspen1.service" in
      let sock_env = std.string.join "\n" sock_unit.sections.Service.Environment in
      let more_state = run (extras & { state.db.folders = ["/var/backup/db", "/home"] }) in
      let offsite =
        run (
          extras
          & {
            destinations = {
              offsite = { repo = "ssh://borg@offsite.example/./aspen2" },
              aspen1 = { repo = "borg@backup.example:.", rsh = "ssh -p 2222" },
            },
          }
        )
      in
      let server = interface.roles.server in
      let mock_server_pkgs = {
        borgbackup = "/nix/store/00000000000000000000000000000000-borgbackup",
      }
      in
      let run_server = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "borgbackup",
              role_name = 'server,
              instance_name = "borgbackup",
              machine_name = "aspen1",
              settings = server & overrides,
              packages = mock_server_pkgs,
            }
          )
        ).output
      in
      let srv_out =
        run_server {
          address = "aspen1.local",
          directory = "/var/lib/borg",
          clients = {
            "britton-desktop" = {
              authorized_keys = ["ssh-ed25519 AAAAdesktop desktop@borg"],
              quota = "2T",
            },
            aspen2 = {
              authorized_keys = ["ssh-ed25519 AAAAaspen2 aspen2@borg"],
              authorized_keys_append_only = ["ssh-ed25519 AAAAaspen2ao aspen2-ao@borg"],
            },
            aspen3 = {
              authorized_keys = ["ssh-ed25519 AAAAaspen3 aspen3@borg"],
              allow_sub_repos = false,
            },
          },
        }
      in
      let srv_host = srv_out.host | onix.host.HostOutput in
      let srv_keys = srv_host.users.borg.authorized_keys in
      let plain_srv_cfg = {
        directory = "/var/lib/borg",
        user = "borg",
        group = "borg",
        shell = "/run/current-system/sw/bin/bash",
        clients = {
          aspen2 = {
            authorized_keys = ["ssh-ed25519 AAAAaspen2 aspen2@borg"],
            authorized_keys_append_only = [],
            allow_sub_repos = true,
          },
        },
      }
      in
      [
        # Folders in state-name order, each once
        more_state.nixos.services.borgbackup.jobs.aspen1.paths == ["/var/backup/db", "/home", "/etc/NetworkManager", "/var", "/root"],
        # An explicit destination overrides the same-named server destination.
        offsite.nixos.services.borgbackup.jobs.aspen1.repo == "borg@backup.example:.",
        offsite.nixos.services.borgbackup.jobs.aspen1.environment.BORG_RSH == "ssh -p 2222",
        # No state: nothing to back up, no job
        (run {}).nixos == { services.openssh.enable = true },
        (run {}).artifact_wiring == [],

        # Server role: static borg:borg user/group, /var/lib/borg root + per-client dirs
        srv_host.users.borg.group == "borg",
        srv_host.users.borg.home == "/var/lib/borg",
        srv_host.users.borg.shell == "/run/current-system/sw/bin/bash",
        std.record.has_field "borg" srv_host.groups,
        srv_host.shells == ["/run/current-system/sw/bin/bash"],
        srv_host.packages == ["/nix/store/00000000000000000000000000000000-borgbackup"],
        srv_host.tmpfiles
        == [
          "d /var/lib/borg 0750 borg borg -",
          "d /var/lib/borg/aspen2 0700 borg borg -",
          "d /var/lib/borg/aspen3 0700 borg borg -",
          "d /var/lib/borg/britton-desktop 0700 borg borg -",
        ],
        # Server role: forced-command authorized_keys in deterministic client order
        std.array.length srv_keys == 4,
        std.array.at 0 srv_keys
        == "command=\"cd /var/lib/borg/aspen2 && /nix/store/00000000000000000000000000000000-borgbackup/bin/borg serve --restrict-to-path /var/lib/borg/aspen2\",restrict ssh-ed25519 AAAAaspen2 aspen2@borg",
        std.array.at 1 srv_keys
        == "command=\"cd /var/lib/borg/aspen2 && /nix/store/00000000000000000000000000000000-borgbackup/bin/borg serve --restrict-to-path /var/lib/borg/aspen2 --append-only\",restrict ssh-ed25519 AAAAaspen2ao aspen2-ao@borg",
        std.array.at 2 srv_keys
        == "command=\"cd /var/lib/borg/aspen3 && /nix/store/00000000000000000000000000000000-borgbackup/bin/borg serve --restrict-to-repository /var/lib/borg/aspen3\",restrict ssh-ed25519 AAAAaspen3 aspen3@borg",
        std.array.at 3 srv_keys
        == "command=\"cd /var/lib/borg/britton-desktop && /nix/store/00000000000000000000000000000000-borgbackup/bin/borg serve --restrict-to-path /var/lib/borg/britton-desktop --storage-quota 2T\",restrict ssh-ed25519 AAAAdesktop desktop@borg",
        # Server role: NixOS parity output
        srv_out.nixos.services.openssh.enable,
        srv_out.nixos.services.borgbackup.repos.aspen2.path == "/var/lib/borg/aspen2",
        srv_out.nixos.services.borgbackup.repos."britton-desktop".quota == "2T",
        # Server role: negative validation tests
        onix.testing.assert_ok (_validate_server_settings_impl plain_srv_cfg),
        onix.testing.assert_error_contains
          (_validate_server_settings_impl (plain_srv_cfg & { directory | force = "relative/borg" }))
          "absolute path",
        onix.testing.assert_error_contains
          (_validate_server_settings_impl (plain_srv_cfg & { shell | force = "/run/current-system/sw/bin/nologin" }))
          "executable login shell",
        onix.testing.assert_error_contains
          (_validate_server_settings_impl (plain_srv_cfg & { clients | force = { empty = { authorized_keys = [], authorized_keys_append_only = [], allow_sub_repos = true } } }))
          "at least one authorized SSH key",
        onix.testing.assert_error_contains
          (_validate_server_settings_impl (plain_srv_cfg & { clients | force = { bad = { authorized_keys = ["ssh-ed25519 AAA\"injected"], authorized_keys_append_only = [], allow_sub_repos = true } } }))
          "no double quotes",

        # Client role: 'artifact mode preserves borgbackup artifact declaration and /run/artifacts paths
        std.record.has_field "borgbackup" art_out.artifacts,
        credentials.assert_no_dangling_credentials art_out,

        # Client role: 'socket mode binds LoadCredential via onix-creds-agent.socket, uses %d/<cred>, zero Clan vars
        !(std.record.has_field "artifacts" sock_out),
        sock_out.artifact_wiring == [],
        sock_unit.sections.Service.LoadCredential
        == ["borgbackup.repokey:/run/onix-creds/socket", "borgbackup.ssh:/run/onix-creds/socket"],
        sock_unit.sections.Unit.After == ["onix-creds-agent.socket"],
        sock_unit.sections.Unit.Wants == ["onix-creds-agent.socket"],
        std.string.contains "%d/borgbackup.repokey" sock_env,
        std.string.contains "%d/borgbackup.ssh" sock_env,
        !(std.string.contains "/run/artifacts/" sock_env),
        !(std.string.contains "/run/artifacts/" sock_out.host.files."borgbackup/aspen1-command.sh".text),
        credentials.assert_no_dangling_credentials sock_out,
        credentials.assert_zero_clan_vars sock_out,
        sock_custom_out.host.units."borgbackup-job-aspen1.service".sections.Service.LoadCredential
        == ["borgbackup.repokey:/run/custom-creds/agent.sock", "borgbackup.ssh:/run/custom-creds/agent.sock"],
        credentials.assert_zero_clan_vars sock_custom_out,
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
