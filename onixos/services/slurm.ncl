# Native OnixOS 3-node Slurm cluster module (`munged.service`, `slurmd.service`,
# and optional `slurmctld.service` on the controller node) supporting direct LAN
# or Tailscale transport with shared MUNGE authentication and AMD GPU GRES.
#
# Emits:
# - Static `munge:munge` and `slurm:slurm` (UID/GID 307, matching NixOS `ids.uids.slurm`)
# - `/etc/slurm/slurm.conf`, `/etc/slurm/cgroup.conf`, `/etc/slurm/plugstack.conf`,
#   `/etc/slurm/mpi.conf`, and optional `/etc/slurm/gres.conf` (AMD GPU GRES on aspen1)
# - `munged.service` using `/etc/munge/munge.key` (or systemd `LoadCredential`)
# - `slurmd.service` (`slurm:slurm` user/group, `SLURM_CONF=/etc/slurm/slurm.conf`)
# - Optional `slurmctld.service` when placed under `roles.controller` or
#   `roles.host` with `role = 'controller`
# - Pure Nushell startup preparation scripts (zero POSIX shell / Python)
# - LAN TCP firewall opening (`6818` on workers; `6817` + `6818` on controllers)
#
# Parity target: modules/slurm/default.nix + modules/slurm/lib.nix.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let is_absolute_path = fun v =>
    std.is_string v && std.string.is_match "^/[^\\n\\r]*$" v
  in
  let is_private_ipv4 = fun addr =>
    std.is_string addr
    && addr != "0.0.0.0"
    && (
      std.string.is_match "^192\\.168\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" addr
      || std.string.is_match "^10\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" addr
      || std.string.is_match "^172\\.(1[6-9]|2[0-9]|3[0-1])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" addr
      || std.string.is_match "^100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" addr
    )
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let PrivateIpv4 = std.contract.from_predicate is_private_ipv4 in
  let SlurmRole = [| 'worker, 'controller |] in
  let SlurmNode = {
    node_addr | PrivateIpv4,
    cpus | onix.PositiveInteger,
    real_memory_mb | onix.PositiveInteger,
    gres | onix.NonEmptyString | optional,
  }
  in
  let GresDevice = {
    name | onix.NonEmptyString | default = "gpu",
    type | onix.NonEmptyString | default = "amd",
    file | AbsolutePath,
  }
  in
  let Partition = {
    name | onix.NonEmptyString,
    nodes | Array onix.NonEmptyString,
    default_partition | Bool | default = false,
    max_time | onix.NonEmptyString | default = "INFINITE",
    state | onix.NonEmptyString | default = "UP",
  }
  in
  let default_nodes = {
    britton-desktop = {
      node_addr = "192.168.1.252",
      cpus = 32,
      real_memory_mb = 53248,
    },
    aspen3 = {
      node_addr = "192.168.1.132",
      cpus = 32,
      real_memory_mb = 106496,
    },
    aspen1 = {
      node_addr = "192.168.1.239",
      cpus = 32,
      real_memory_mb = 98304,
      gres = "gpu:amd:1",
    },
  }
  in
  let default_partitions = [
    {
      name = "batch",
      nodes = ["britton-desktop", "aspen3", "aspen1"],
      default_partition = true,
      max_time = "INFINITE",
      state = "UP",
    },
    {
      name = "compute",
      nodes = ["aspen3", "aspen1"],
      default_partition = false,
      max_time = "INFINITE",
      state = "UP",
    },
  ]
  in
  let default_gres_devices = [
    {
      name = "gpu",
      type = "amd",
      file = "/dev/dri/renderD128",
    },
  ]
  in
  let forbidden_secret_fields = [
    "munge_key",
    "munge_secret",
    "private_key",
    "secret_key",
  ]
  in
  let shared_settings = {
    role
      | doc "Node role when using roles.host ('worker or 'controller); overridden by roles.worker / roles.controller."
      | std.enum.TagOrString
      | SlurmRole
      | default
      = 'worker,
    cluster_name
      | doc "Slurm ClusterName shared across all cluster nodes."
      | onix.NonEmptyString
      | default
      = "onix-fleet",
    control_machine
      | doc "Short hostname of the Slurm controller (must exist in nodes)."
      | onix.NonEmptyString
      | default
      = "britton-desktop",
    slurmctld_port
      | doc "TCP port for slurmctld."
      | onix.Port
      | default
      = 6817,
    slurmd_port
      | doc "TCP port for slurmd."
      | onix.Port
      | default
      = 6818,
    slurmctld_timeout_seconds
      | doc "SlurmctldTimeout in seconds."
      | onix.PositiveInteger
      | default
      = 120,
    slurmd_timeout_seconds
      | doc "SlurmdTimeout in seconds."
      | onix.PositiveInteger
      | default
      = 300,
    return_to_service_mode
      | doc "Slurm ReturnToService mode (2 = auto-return after transient down/reboot)."
      | std.number.Nat
      | default
      = 2,
    slurm_user
      | doc "Static system user running Slurm daemons (matching UID across all cluster nodes)."
      | onix.UnixName
      | default
      = "slurm",
    slurm_group
      | doc "Static primary group for Slurm daemons."
      | onix.UnixName
      | default
      = "slurm",
    slurm_uid
      | doc "Static numeric UID for the slurm user (307 matches NixOS ids.uids.slurm across nodes)."
      | std.number.Nat
      | default
      = 307,
    slurm_gid
      | doc "Static numeric GID for the slurm group (307 matches NixOS ids.gids.slurm across nodes)."
      | std.number.Nat
      | default
      = 307,
    munge_user
      | doc "Static system user running munged.service."
      | onix.UnixName
      | default
      = "munge",
    munge_group
      | doc "Static primary group for munged.service."
      | onix.UnixName
      | default
      = "munge",
    munge_key_path
      | doc "Path to the shared 1024-byte MUNGE key (default /etc/munge/munge.key)."
      | AbsolutePath
      | default
      = "/etc/munge/munge.key",
    munge_key_credential_path
      | doc "Optional decrypted secret path passed via systemd LoadCredential=munge.key:<path>; overrides munge_key_path when set (rejects raw /run/secrets/...)."
      | credentials.SecretPath
      | optional,
    state_save_location
      | doc "Directory where slurmctld persists cluster state."
      | AbsolutePath
      | default
      = "/var/spool/slurmctld",
    slurmd_spool_dir
      | doc "Directory where slurmd stores node spool files."
      | AbsolutePath
      | default
      = "/var/spool/slurmd",
    pmix_tmp_dir
      | doc "PMIx temporary directory base written to mpi.conf."
      | AbsolutePath
      | default
      = "/tmp/pmix",
    job_user
      | doc "Shared account owning the uniform Slurm job work_dir across nodes."
      | onix.UnixName
      | default
      = "brittonr",
    job_group
      | doc "Shared group owning the uniform Slurm job work_dir across nodes."
      | onix.UnixName
      | default
      = "brittonr",
    job_home
      | doc "Home directory for job_user."
      | AbsolutePath
      | default
      = "/home/brittonr",
    work_dir
      | doc "Shared Slurm job work directory created via tmpfiles."
      | AbsolutePath
      | default
      = "/home/brittonr/.local/state/kiln-fleet/slurm-work",
    nodes
      | doc "Static Slurm node definitions keyed by short hostname."
      | { _ : SlurmNode }
      | default
      = default_nodes,
    partitions
      | doc "Slurm partition definitions."
      | Array Partition
      | default
      = default_partitions,
    enable_gpu_gres
      | doc "Enable GresTypes=gpu in slurm.conf and emit /etc/slurm/gres.conf for local GPU devices."
      | Bool
      | default
      = true,
    gres_devices
      | doc "Local GRES devices written to /etc/slurm/gres.conf when enable_gpu_gres is true."
      | Array GresDevice
      | default
      = default_gres_devices,
    lan_interface
      | doc "Optional LAN interface name (e.g. enp191s0) scoping TCP Slurm firewall rules."
      | onix.NonEmptyString
      | optional,
    open_firewall
      | doc "Open TCP slurmd_port (6818) on workers and slurmctld_port (6817) + slurmd_port (6818) on controllers."
      | Bool
      | default
      = true,
    enable_worker_on_controller
      | doc "Also run slurmd.service on controller nodes (matches britton-desktop controller+worker topology)."
      | Bool
      | default
      = true,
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
  }
  in
  let _validate_settings_impl = fun cfg machine_name =>
    let present_forbidden =
      forbidden_secret_fields
      |> std.array.filter (fun f => std.record.has_field f cfg)
    in
    let node_vals = std.record.values cfg.nodes in
    let bad_ips = node_vals |> std.array.filter (fun n => !(is_private_ipv4 n.node_addr)) in
    let bad_part_nodes =
      cfg.partitions
      |> std.array.flat_map (fun part => part.nodes)
      |> std.array.filter (fun n => !(std.record.has_field n cfg.nodes))
    in
    if std.array.length present_forbidden > 0 then
      'Error { message = "slurm rejects inline secret fields: %{std.string.join ", " present_forbidden}" }
    else if !(std.record.has_field cfg.control_machine cfg.nodes) then
      'Error { message = "slurm control_machine '%{cfg.control_machine}' is not declared in nodes" }
    else if !(std.record.has_field machine_name cfg.nodes) then
      'Error { message = "slurm host '%{machine_name}' is not declared in nodes" }
    else if std.array.length bad_ips > 0 then
      'Error { message = "slurm requires private RFC1918 or Tailscale IPv4 addresses for all nodes" }
    else if std.array.length cfg.partitions == 0 then
      'Error { message = "slurm requires at least one partition" }
    else if std.array.length bad_part_nodes > 0 then
      'Error { message = "slurm partition references undeclared node(s): %{std.string.join ", " bad_part_nodes}" }
    else if cfg.slurmctld_port == cfg.slurmd_port then
      'Error { message = "slurm slurmctld_port and slurmd_port must be distinct" }
    else if std.record.has_field "lan_interface" cfg && (cfg.lan_interface == "" || cfg.lan_interface == "lo") then
      'Error { message = "slurm lan_interface must name a non-loopback interface" }
    else if !(is_absolute_path cfg.munge_key_path) then
      'Error { message = "slurm munge_key_path must be an absolute path" }
    else if std.record.has_field "munge_key_credential_path" cfg && credentials.is_forbidden_secret_path cfg.munge_key_credential_path then
      'Error { message = "slurm munge_key_credential_path rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if std.record.has_field "munge_key_credential_path" cfg && !(credentials.is_valid_secret_path cfg.munge_key_credential_path) then
      'Error { message = "slurm munge_key_credential_path must be a valid absolute secret path" }
    else
      'Ok
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/slurm",
        description = "Native OnixOS Slurm compute cluster node (munged.service, slurmd.service, optional slurmctld.service) with cgroup v2 containment, AMD GPU GRES support, and LAN TCP 6818 firewalling.",
        categories = ["compute", "cluster", "slurm"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use modules/slurm; this module emits native OnixOS systemd-host munged.service, slurmd.service, optional slurmctld.service, /etc/slurm/*.conf, and LAN TCP firewall rules.",
          },
        ],
      },
      packages = [
        "coreutils",
        "munge",
        "nushell",
        "slurm",
      ],
      roles = {
        worker = shared_settings,
        controller = shared_settings & { role | default = 'controller },
        host = shared_settings,
      },
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings in
      let _validated =
        _validate_settings_impl cfg args.machine_name
        |> match {
          'Ok => true,
          'Error e => std.fail_with e.message,
        }
      in
      let is_controller =
        if args.role_name == 'controller then
          true
        else if args.role_name == 'worker then
          false
        else
          std.to_string cfg.role == "controller"
      in
      let run_slurmd = !is_controller || cfg.enable_worker_on_controller in
      let control_node = std.record.get cfg.control_machine cfg.nodes in
      let sorted_node_names =
        cfg.nodes
        |> std.record.fields
        |> std.array.sort std.string.compare
      in
      let any_node_gres =
        cfg.enable_gpu_gres
        && (
          cfg.nodes
          |> std.record.values
          |> std.array.any (fun n => std.record.has_field "gres" n)
        )
      in
      let node_lines =
        sorted_node_names
        |> std.array.map (fun name =>
          let n = std.record.get name cfg.nodes in
          let gres_suffix =
            if cfg.enable_gpu_gres && std.record.has_field "gres" n then
              " Gres=%{n.gres}"
            else
              ""
          in
          "NodeName=%{name} NodeAddr=%{n.node_addr} CPUs=%{std.to_string n.cpus} RealMemory=%{std.to_string n.real_memory_mb}%{gres_suffix} State=UNKNOWN"
        )
        |> std.string.join "\n"
      in
      let partition_lines =
        cfg.partitions
        |> std.array.map (fun part =>
          let def_str = if part.default_partition then "YES" else "NO" in
          "PartitionName=%{part.name} Nodes=%{std.string.join "," part.nodes} Default=%{def_str} MaxTime=%{part.max_time} State=%{part.state}"
        )
        |> std.string.join "\n"
      in
      let gres_types_line = if any_node_gres then "GresTypes=gpu\n" else "" in
      let slurm_conf =
        m%"
          ClusterName=%{cfg.cluster_name}
          StateSaveLocation=%{cfg.state_save_location}
          SlurmUser=%{cfg.slurm_user}
          SlurmctldHost=%{cfg.control_machine}(%{control_node.node_addr})
          SlurmctldPort=%{std.to_string cfg.slurmctld_port}
          SlurmdPort=%{std.to_string cfg.slurmd_port}
          AuthType=auth/munge
          CryptoType=crypto/munge
          ReturnToService=%{std.to_string cfg.return_to_service_mode}
          SlurmctldTimeout=%{std.to_string cfg.slurmctld_timeout_seconds}
          SlurmdTimeout=%{std.to_string cfg.slurmd_timeout_seconds}
          SelectType=select/cons_tres
          SelectTypeParameters=CR_Core_Memory
          ProctrackType=proctrack/cgroup
          TaskPlugin=task/cgroup
          PlugStackConfig=/etc/slurm/plugstack.conf
          MpiDefault=none
          SlurmctldPidFile=/run/slurm/slurmctld.pid
          SlurmdPidFile=/run/slurm/slurmd.pid
          SlurmdSpoolDir=%{cfg.slurmd_spool_dir}
          %{gres_types_line}%{node_lines}
          %{partition_lines}
        "%
      in
      let cgroup_conf =
        m%"
          CgroupPlugin=autodetect
          ConstrainCores=yes
          ConstrainRAMSpace=yes
          ConstrainDevices=yes
        "%
      in
      let mpi_conf = "PMIxCliTmpDirBase=%{cfg.pmix_tmp_dir}\n" in
      let gres_conf_lines =
        cfg.gres_devices
        |> std.array.map (fun d => "Name=%{d.name} Type=%{d.type} File=%{d.file}")
        |> std.string.join "\n"
      in
      let gres_file =
        if cfg.enable_gpu_gres && std.array.length cfg.gres_devices > 0 then
          { "slurm/gres.conf".text = "%{gres_conf_lines}\n" }
        else
          {}
      in
      let is_socket_mode = cfg.credentials_mode == 'socket in
      let use_munge_cred = is_socket_mode || std.record.has_field "munge_key_credential_path" cfg in
      let effective_munge_key =
        if use_munge_cred then "%d/munge.key" else cfg.munge_key_path
      in
      let munge_cred_source =
        if std.record.has_field "munge_key_credential_path" cfg then
          cfg.munge_key_credential_path
        else
          cfg.munge_key_path
      in
      let munge_cred_opt =
        if use_munge_cred then
          {
            LoadCredential = [
              (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "munge.key" munge_cred_source).directive,
            ],
          }
        else
          {}
      in
      let munge_prepare_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Verify MUNGE key path exists with strict 0400 permissions before starting munged.
          let key_path = %{nu_quote cfg.munge_key_path}
          if not ($key_path | path exists) {
            print -e $"slurm/munged: missing key file at ($key_path)"
            exit 1
          }
          ^%{p.coreutils}/bin/chmod 0400 $key_path
        "%
      in
      let munge_prestart_opt =
        if use_munge_cred then
          {}
        else
          { ExecStartPre = "+%{p.nushell}/bin/nu --no-config-file /etc/slurm/munge-prepare.nu" }
      in
      let munged_unit = {
        "munged.service" = {
          sections = {
            Unit =
              {
                Description = "MUNGE authentication daemon",
                Documentation = ["man:munged(8)", "man:mungekey(8)"],
              }
              & credentials.socket_unit_ordering cfg.credentials_mode ["network-online.target", "time-sync.target"] ["network-online.target", "time-sync.target"],
            Service =
              {
                Type = "simple",
                User = cfg.munge_user,
                Group = cfg.munge_group,
                StateDirectory = "munge",
                StateDirectoryMode = "0711",
                RuntimeDirectory = "munge",
                RuntimeDirectoryMode = "0755",
                ExecStart =
                  if use_munge_cred then
                    "%{p.munge}/bin/munged --foreground --force --key-file %{effective_munge_key}"
                  else
                    "%{p.munge}/bin/munged --foreground --key-file %{effective_munge_key}",
                Restart = "on-failure",
                RestartSec = "5",
                UMask = "0077",
                NoNewPrivileges = "true",
                PrivateTmp = "true",
                ProtectHome = "true",
                ProtectSystem = "strict",
                RestrictSUIDSGID = "true",
                LockPersonality = "true",
              }
              & munge_cred_opt
              & munge_prestart_opt,
          },
          wanted_by = ["multi-user.target"],
        },
      }
      in
      let slurmd_after =
        ["munged.service", "network-online.target", "remote-fs.target"]
        @ (if is_controller then ["slurmctld.service"] else [])
      in
      let slurmd_unit =
        if run_slurmd then
          {
            "slurmd.service" = {
              sections = {
                Unit = {
                  Description = "Slurm node daemon (%{cfg.cluster_name})",
                  After = slurmd_after,
                  Requires = ["munged.service"],
                  Wants = ["network-online.target"],
                },
                Service = {
                  Type = "simple",
                  # slurmd must run as root to launch job steps as arbitrary users
                  # and create transient slurmstepd systemd cgroup scopes via D-Bus.
                  RuntimeDirectory = "slurm",
                  RuntimeDirectoryMode = "0755",
                  RuntimeDirectoryPreserve = "yes",
                  Environment = [
                    "SLURM_CONF=/etc/slurm/slurm.conf",
                    "PATH=%{p.slurm}/bin:%{p.munge}/bin:%{p.coreutils}/bin",
                  ],
                  ExecStart = "%{p.slurm}/bin/slurmd -D -f /etc/slurm/slurm.conf",
                  ExecReload = "%{p.coreutils}/bin/kill -HUP $MAINPID",
                  KillMode = "process",
                  LimitMEMLOCK = "infinity",
                  Delegate = "yes",
                  DelegateSubgroup = "slurmd",
                  Restart = "on-failure",
                  RestartSec = "5",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in
      let slurmctld_unit =
        if is_controller then
          {
            "slurmctld.service" = {
              sections = {
                Unit = {
                  Description = "Slurm controller daemon (%{cfg.cluster_name})",
                  After = ["network-online.target", "munged.service"],
                  Requires = ["munged.service"],
                  Wants = ["network-online.target"],
                  PartOf = ["munged.service"],
                },
                Service = {
                  Type = "simple",
                  User = cfg.slurm_user,
                  Group = cfg.slurm_group,
                  RuntimeDirectory = "slurm",
                  RuntimeDirectoryMode = "0755",
                  RuntimeDirectoryPreserve = "yes",
                  Environment = [
                    "SLURM_CONF=/etc/slurm/slurm.conf",
                    "PATH=%{p.slurm}/bin:%{p.munge}/bin:%{p.coreutils}/bin",
                  ],
                  ExecStart = "%{p.slurm}/bin/slurmctld -D -f /etc/slurm/slurm.conf",
                  ExecReload = "%{p.coreutils}/bin/kill -HUP $MAINPID",
                  Restart = "on-failure",
                  RestartSec = "5",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in
      let tcp_ports =
        (if is_controller then [cfg.slurmctld_port] else [])
        @ (if run_slurmd then [cfg.slurmd_port] else [])
      in
      let firewall_out =
        if !cfg.open_firewall then
          {}
        else if std.record.has_field "lan_interface" cfg then
          {
            interfaces."%{cfg.lan_interface}" = {
              allowed_tcp_ports = tcp_ports,
              allowed_udp_ports = [],
            },
          }
        else
          {
            allowed_tcp_ports = tcp_ports,
            allowed_udp_ports = [],
          }
      in
      let artifact_specs =
        if std.record.has_field "munge_key_credential_path" cfg then
          [{ path = cfg.munge_key_credential_path, shared = true, secret = true }]
        else
          []
      in
      {
        output =
          {
            host = {
              packages = [p.slurm, p.munge, p.nushell],
              users = {
                "%{cfg.munge_user}" = {
                  group = cfg.munge_group,
                  description = "MUNGE authentication daemon",
                },
                "%{cfg.slurm_user}" = {
                  uid = cfg.slurm_uid,
                  group = cfg.slurm_group,
                  extra_groups = if cfg.enable_gpu_gres then ["render", "video"] else [],
                  description = "Slurm workload manager daemon",
                },
              },
              groups = {
                "%{cfg.munge_group}" = {},
                "%{cfg.slurm_group}" = { gid = cfg.slurm_gid },
              },
              environment = {
                SLURM_CONF = "/etc/slurm/slurm.conf",
              },
              tmpfiles =
                [
                  "d /etc/munge 0700 %{cfg.munge_user} %{cfg.munge_group} -",
                  "d %{cfg.slurmd_spool_dir} 0755 %{cfg.slurm_user} %{cfg.slurm_group} -",
                  "d %{cfg.pmix_tmp_dir} 0755 root root -",
                  "d %{cfg.job_home}/.local 0755 %{cfg.job_user} %{cfg.job_group} -",
                  "d %{cfg.job_home}/.local/state 0755 %{cfg.job_user} %{cfg.job_group} -",
                  "d %{cfg.job_home}/.local/state/kiln-fleet 0700 %{cfg.job_user} %{cfg.job_group} -",
                  "d %{cfg.work_dir} 0750 %{cfg.job_user} %{cfg.job_group} -",
                ]
                @ (
                  if is_controller then
                    ["d %{cfg.state_save_location} 0755 %{cfg.slurm_user} %{cfg.slurm_group} -"]
                  else
                    []
                ),
              files =
                {
                  "slurm/slurm.conf".text = slurm_conf,
                  "slurm/cgroup.conf".text = cgroup_conf,
                  "slurm/plugstack.conf".text = "\n",
                  "slurm/mpi.conf".text = mpi_conf,
                  "slurm/munge-prepare.nu" = {
                    text = munge_prepare_script,
                    mode = "0755",
                  },
                }
                & gres_file,
              units = munged_unit & slurmd_unit & slurmctld_unit,
              firewall = firewall_out,
            },
          }
          & credentials.output_artifacts_for_mode cfg.credentials_mode onix artifact_specs,
      },

    tests | not_exported =
      let defaults = interface.roles.worker in
      let mock_pkgs = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        munge = "/nix/store/00000000000000000000000000000000-munge",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        slurm = "/nix/store/00000000000000000000000000000000-slurm",
      }
      in
      let run_output = fun role machine overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "slurm",
              role_name = role,
              instance_name = "slurm",
              machine_name = machine,
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let run = fun role machine overrides => (run_output role machine overrides).host | onix.host.HostOutput in
      let aspen1 = run 'worker "aspen1" { lan_interface = "enp191s0" } in
      let aspen1_cred_out = run_output 'host "aspen1" { munge_key_credential_path = "/run/artifacts/slurm-munge-key/munge.key" } in
      let aspen1_cred = aspen1_cred_out.host | onix.host.HostOutput in
      let ctrl = run 'controller "britton-desktop" { lan_interface = "enp191s0" } in
      let slurm_conf = aspen1.files."slurm/slurm.conf".text in
      let cgroup_conf = aspen1.files."slurm/cgroup.conf".text in
      let gres_conf = aspen1.files."slurm/gres.conf".text in
      let munge_nu = aspen1.files."slurm/munge-prepare.nu".text in
      let plain_cfg = {
        role = 'worker,
        cluster_name = "onix-fleet",
        control_machine = "britton-desktop",
        slurmctld_port = 6817,
        slurmd_port = 6818,
        slurmctld_timeout_seconds = 120,
        slurmd_timeout_seconds = 300,
        return_to_service_mode = 2,
        slurm_user = "slurm",
        slurm_group = "slurm",
        slurm_uid = 307,
        slurm_gid = 307,
        munge_user = "munge",
        munge_group = "munge",
        munge_key_path = "/etc/munge/munge.key",
        state_save_location = "/var/spool/slurmctld",
        slurmd_spool_dir = "/var/spool/slurmd",
        pmix_tmp_dir = "/tmp/pmix",
        job_user = "brittonr",
        job_group = "brittonr",
        job_home = "/home/brittonr",
        work_dir = "/home/brittonr/.local/state/kiln-fleet/slurm-work",
        nodes = default_nodes,
        partitions = default_partitions,
        enable_gpu_gres = true,
        gres_devices = default_gres_devices,
        open_firewall = true,
        enable_worker_on_controller = true,
      }
      in
      let bad_nodes =
        default_nodes
        & { aspen1 = default_nodes.aspen1 & { node_addr | force = "8.8.8.8" } }
      in
      [
        # Positive: aspen1 worker munged + slurmd + configs + AMD GPU GRES + LAN TCP 6818
        aspen1.users.munge.group == "munge",
        aspen1.users.slurm.group == "slurm",
        aspen1.users.slurm.uid == 307,
        aspen1.groups.slurm.gid == 307,
        aspen1.environment.SLURM_CONF == "/etc/slurm/slurm.conf",
        std.record.has_field "munged.service" aspen1.units,
        std.record.has_field "slurmd.service" aspen1.units,
        !(std.record.has_field "slurmctld.service" aspen1.units),
        aspen1.units."munged.service".sections.Service.User == "munge",
        std.string.contains "--foreground --key-file /etc/munge/munge.key" aspen1.units."munged.service".sections.Service.ExecStart,
        !(std.record.has_field "User" aspen1.units."slurmd.service".sections.Service),
        !(std.record.has_field "Group" aspen1.units."slurmd.service".sections.Service),
        std.string.contains "slurmd -D -f /etc/slurm/slurm.conf" aspen1.units."slurmd.service".sections.Service.ExecStart,
        std.string.contains "SlurmctldHost=britton-desktop(192.168.1.252)" slurm_conf,
        std.string.contains "NodeName=aspen1 NodeAddr=192.168.1.239 CPUs=32 RealMemory=98304 Gres=gpu:amd:1 State=UNKNOWN" slurm_conf,
        std.string.contains "GresTypes=gpu" slurm_conf,
        std.string.contains "CgroupPlugin=autodetect" cgroup_conf,
        std.string.contains "ConstrainRAMSpace=yes" cgroup_conf,
        std.string.contains "Name=gpu Type=amd File=/dev/dri/renderD128" gres_conf,
        aspen1.firewall.interfaces.enp191s0.allowed_tcp_ports == [6818],
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" munge_nu,
        !(std.string.contains "/bin/sh" munge_nu),
        !(std.string.contains "/bin/bash" munge_nu),

        # Positive: credential-backed munged
        aspen1_cred.units."munged.service".sections.Service.LoadCredential
        == ["munge.key:/run/artifacts/slurm-munge-key/munge.key"],
        aspen1_cred_out.artifacts."slurm-munge-key".shared,
        aspen1_cred_out.artifacts."slurm-munge-key".files."munge.key".secret,
        credentials.assert_no_dangling_credentials aspen1_cred_out,
        std.string.contains "--key-file %d/munge.key" aspen1_cred.units."munged.service".sections.Service.ExecStart,

        # Positive: controller role emits slurmctld + slurmd and opens 6817 + 6818
        std.record.has_field "slurmctld.service" ctrl.units,
        std.record.has_field "slurmd.service" ctrl.units,
        ctrl.firewall.interfaces.enp191s0.allowed_tcp_ports == [6817, 6818],

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg "aspen1"),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { munge_key = "inline-secret" }) "aspen1")
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl plain_cfg "aspen2")
          "not declared in nodes",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { nodes | force = bad_nodes }) "aspen1")
          "private RFC1918 or Tailscale IPv4",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { slurmd_port | force = 6817 }) "aspen1")
          "must be distinct",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { lan_interface = "lo" }) "aspen1")
          "non-loopback interface",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { munge_key_credential_path = "/run/secrets/vars/slurm-munge-key/munge.key" }) "aspen1")
          "/run/secrets",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
