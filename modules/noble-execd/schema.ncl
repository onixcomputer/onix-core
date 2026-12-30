{
  peer = {
    execdBinary = {
      type = "string",
      default = "/run/current-system/sw/bin/noble-execd",
      description = "Absolute path to the noble-execd Unix-socket admission daemon binary",
    },
    execBinary = {
      type = "string",
      default = "/run/current-system/sw/bin/noble-exec",
      description = "Absolute path to the noble-exec binfmt_misc execution trampoline binary",
    },
    socketPath = {
      type = "string",
      default = "/run/noble-execd/execd.sock",
      description = "Absolute Unix domain socket path under /run/ for noble-execd ExecAdmit RPC",
    },
    cacheDir = {
      type = "string",
      default = "/var/cache/noble-execd",
      description = "Absolute path to the verified content-addressed ELF cache directory (mode 0700)",
    },
    lmsPubkeyFile = {
      type = "nullable_string",
      default = null,
      description = "Absolute path to the offline-provisioned SP 800-208 LMS production root public key JSON (required when requireProductionLmsKey = true)",
    },
    requireProductionLmsKey = {
      type = "bool",
      default = true,
      description = "Fail-closed guard requiring a non-null absolute lmsPubkeyFile path at NixOS evaluation time",
    },
    binfmtEnable = {
      type = "bool",
      default = false,
      description = "Opt-in zero-kernel-patch Linux binfmt_misc registration for .npkg v3 executables (NPKG\\x03\\x00\\x00\\x00) pointing to execBinary",
    },
    maxConcurrentJobs = {
      type = "number",
      default = 8,
      description = "Bounded concurrency limit for noble-execd admission jobs (1..=64)",
    },
    memoryMax = {
      type = "string",
      default = "1G",
      description = "Systemd MemoryMax cgroup ceiling for noble-execd.service",
    },
    cpuQuota = {
      type = "string",
      default = "200%",
      description = "Systemd CPUQuota cgroup ceiling for noble-execd.service",
    },
  },
}
