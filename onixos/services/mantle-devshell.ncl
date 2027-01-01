# Declarative Zero-Nix Mantle DevShell Fleet Module for OnixOS `systemd-host`.
#
# Configures system-wide Mantle devShell support without requiring a Nix daemon
# or `nix` / `nix-store` binaries:
#   - `/etc/mantle/devshell.toml` (substituters, devShell CAS URLs, optional
#     remote eval host, and GC root directory)
#   - `/etc/direnv/lib/zz-mantle-direnv.sh` (transparent `use_mantle`,
#     `use_flake`, and `use_devenv` using fast-path `mantle direnv export` with
#     automatic fallback to `mantle shell --print-env sh`)
#   - `/etc/profile.d/mantle-devshell.sh` and `/etc/fish/conf.d/mantle-devshell.fish`
#     exporting configured `MANTLE_SUBSTITUTERS`, `MANTLE_DEVSHELL_CACHE_URLS`,
#     and `MANTLE_REMOTE_EVAL_HOST` when set
#   - `RUSTC_WRAPPER` / `mantle-rust-cache` fleet integration (`enable_rust_cache_wrapper`,
#     default true): exports `MANTLE_RUST_CACHE_POLICY`, `KILN_MANTLE_RUST_CACHE_SOCKET`,
#     and `MANTLE_RUST_CACHE_CAS_ENDPOINT` (`http://127.0.0.1:7780` backed by direct-LAN
#     Iroh `:7781`) in host environment, and installs guarded shell/fish/Nushell helper
#     snippets (`/etc/profile.d/mantle-rust-cache.sh`, `/etc/fish/conf.d/mantle-rust-cache.fish`,
#     `/etc/mantle/rust-cache-env.nu`, plus opt-in `/etc/mantle/rust-cache.env`) that
#     dynamically export `RUSTC_WRAPPER` only when the wrapper binary is executable, the
#     policy is readable, and the daemon socket is active (never unconditionally forcing
#     `RUSTC_WRAPPER` into `/etc/pam/environment` before the wrapper binary is installed)
#   - Optional (`enable_compat_shims = true`) `/etc/mantle/compat-shims.json` +
#     idempotent `mantle-devshell-setup.service` oneshot installing drop-in
#     `devenv`/`nix`/`nix-shell` shims without clobbering real Nix binaries.
fun onix =>
  let has_traversal = fun path =>
    path
    |> std.string.split "/"
    |> std.array.any (fun seg => seg == "..")
  in
  let is_valid_abs_dir = fun path =>
    std.is_string path
    && path != "/"
    && std.string.is_match "^/[A-Za-z0-9._/@:+-]+$" path
    && !(has_traversal path)
  in
  let has_cgnat_or_tailnet_url = fun url =>
    std.is_string url
    && (
      std.string.is_match "^[A-Za-z0-9+.-]+://([^/@]+@)?100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.[0-9]{1,3}\\.[0-9]{1,3}([:/]|$)" url
      || std.string.is_match "^[A-Za-z0-9+.-]+://([^/@]+@)?[^/?#:]+\\.ts\\.net([:/]|$)" (std.string.lowercase url)
    )
  in
  let is_valid_url = fun url =>
    std.is_string url
    && std.string.is_match "^(https?|iroh|file|s3)://[^\\s\"'\\\\]+$" url
    && !(has_cgnat_or_tailnet_url url)
  in
  let is_valid_remote_host = fun host =>
    std.is_string host
    && (host == "" || std.string.is_match "^[A-Za-z0-9._@:-]+$" host)
  in
  let is_valid_compile_slot_fairness = fun mode =>
    std.is_string mode
    && std.array.elem mode ["fifo", "fewest-held"]
  in
  let _validate_settings_impl = fun cfg =>
    if !(is_valid_abs_dir cfg.gc_root_dir) then
      'Error {
        message = "mantle-devshell: gc_root_dir must be a safe non-root absolute path without '..' or whitespace (got '%{cfg.gc_root_dir}')",
      }
    else if !(is_valid_abs_dir cfg.compat_shim_dir) then
      'Error {
        message = "mantle-devshell: compat_shim_dir must be a safe non-root absolute path without '..' or whitespace (got '%{cfg.compat_shim_dir}')",
      }
    else if !(is_valid_abs_dir cfg.rustc_wrapper_bin) then
      'Error {
        message = "mantle-devshell: rustc_wrapper_bin must be a safe non-root absolute path without '..' or whitespace (got '%{cfg.rustc_wrapper_bin}')",
      }
    else if !(is_valid_abs_dir cfg.rust_cache_policy_file) then
      'Error {
        message = "mantle-devshell: rust_cache_policy_file must be a safe non-root absolute path without '..' or whitespace (got '%{cfg.rust_cache_policy_file}')",
      }
    else if !(is_valid_abs_dir cfg.rust_cache_socket) then
      'Error {
        message = "mantle-devshell: rust_cache_socket must be a safe non-root absolute path without '..' or whitespace (got '%{cfg.rust_cache_socket}')",
      }
    else if !(is_valid_abs_dir cfg.gocache_prog_bin) then
      'Error {
        message = "mantle-devshell: gocache_prog_bin must be a safe non-root absolute path without '..' or whitespace (got '%{cfg.gocache_prog_bin}')",
      }
    else if !(is_valid_abs_dir cfg.gocache_dir) then
      'Error {
        message = "mantle-devshell: gocache_dir must be a safe non-root absolute path without '..' or whitespace (got '%{cfg.gocache_dir}')",
      }
    else if !(is_valid_abs_dir cfg.cc_cache_socket) then
      'Error {
        message = "mantle-devshell: cc_cache_socket must be a safe non-root absolute path without '..' or whitespace (got '%{cfg.cc_cache_socket}')",
      }
    else if !(is_valid_compile_slot_fairness cfg.compile_slot_fairness) then
      'Error {
        message = "mantle-devshell: compile_slot_fairness must be one of 'fifo' or 'fewest-held' (got '%{cfg.compile_slot_fairness}')",
      }
    else if !(is_valid_url cfg.rust_cache_cas_endpoint) then
      'Error {
        message = "mantle-devshell: rust_cache_cas_endpoint must be a valid non-CGNAT http(s)/iroh/file/s3 URL without whitespace or quotes (got '%{cfg.rust_cache_cas_endpoint}')",
      }
    else if !(std.array.all is_valid_url cfg.substituters) then
      'Error {
        message = "mantle-devshell: every substituters entry must be a valid non-CGNAT http(s)/iroh/file/s3 URL without whitespace or quotes",
      }
    else if !(std.array.all is_valid_url cfg.devshell_cache_urls) then
      'Error {
        message = "mantle-devshell: every devshell_cache_urls entry must be a valid non-CGNAT http(s)/iroh/file/s3 URL without whitespace or quotes",
      }
    else if !(is_valid_remote_host cfg.remote_eval_host) then
      'Error {
        message = "mantle-devshell: remote_eval_host must be empty or a valid SSH host/target without shell metacharacters (got '%{cfg.remote_eval_host}')",
      }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  let toml_string = fun s =>
    let escaped =
      s
      |> std.string.replace "\\" "\\\\"
      |> std.string.replace "\"" "\\\""
    in
    "\"%{escaped}\""
  in
  let toml_string_array = fun xs =>
    "[" ++ (xs |> std.array.map toml_string |> std.string.join ", ") ++ "]"
  in
  let toml_bool = fun b => if b then "true" else "false" in
  let sh_single_quote = fun s =>
    let escaped = std.string.replace "'" "'\\''" s in
    "'%{escaped}'"
  in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/mantle-devshell",
        description = "Zero-Nix Mantle devShell fleet integration: /etc/mantle/devshell.toml, system-wide direnv stdlib & shell profile hooks, GC root directory, and optional devenv/nix compat shims.",
        categories = ["dev", "mantle", "shell", "onixos"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Installs system-wide /etc/mantle, /etc/direnv/lib, /etc/profile.d, tmpfiles, and boot setup units on native zero-Nix OnixOS systemd-host machines.",
          },
        ],
      },
      packages = [
        "bash",
        "coreutils",
        "direnv",
        "mantle-bin",
      ],
      roles.default = {
        enable_direnv_stdlib
          | doc "Install system-wide /etc/direnv/lib/zz-mantle-direnv.sh (use_mantle, use_flake, use_devenv) and /etc/profile.d/mantle-devshell.sh."
          | Bool
          | default
          = true,
        enable_compat_shims
          | doc "Install /etc/mantle/compat-shims.json and mantle-devshell-setup.service to idempotently deploy drop-in devenv/nix/nix-shell shims without clobbering real Nix binaries."
          | Bool
          | default
          = false,
        compat_shim_dir
          | doc "Target directory for drop-in Mantle compat shims when enable_compat_shims is true."
          | String
          | default
          = "/usr/local/bin",
        substituters
          | doc "Ordered binary cache substituter URLs for zero-Nix devShell store-path materialisation."
          | Array String
          | default
          = ["https://cache.nixos.org"],
        devshell_cache_urls
          | doc "Optional remote content-addressed devShell cache HTTP/Iroh URLs."
          | Array String
          | default
          = [],
        remote_eval_host
          | doc "Optional SSH host for zero-touch remote devShell evaluation when local locks and CAS miss."
          | String
          | default
          = "",
        gc_root_dir
          | doc "Directory holding automatic Mantle devShell GC root manifests and symlinks."
          | String
          | default
          = "/var/lib/mantle/gcroots/devshells",
        enable_rust_cache_wrapper
          | doc "Wire RUSTC_WRAPPER and mantle-rust-cache environment/profile snippets so Cargo builds share compiled crate artifacts via mantle-rust-cache (127.0.0.1:7780 + direct-LAN Iroh :7781)."
          | Bool
          | default
          = true,
        rustc_wrapper_bin
          | doc "Absolute path to the mantle-rustc-wrapper binary exported as RUSTC_WRAPPER when enable_rust_cache_wrapper is true."
          | String
          | default
          = "/run/current-system/sw/bin/mantle-rustc-wrapper",
        rust_cache_policy_file
          | doc "Absolute path to the Mantle rust-cache wrapper policy JSON exported as MANTLE_RUST_CACHE_POLICY."
          | String
          | default
          = "/etc/kiln/mantle-rust-cache-policy.json",
        rust_cache_socket
          | doc "Absolute path to the mantle-rust-cache Unix-domain socket exported as KILN_MANTLE_RUST_CACHE_SOCKET."
          | String
          | default
          = "/run/mantle-rust-cache/daemon.sock",
        rust_cache_cas_endpoint
          | doc "Loopback HTTP CAS endpoint (127.0.0.1:7780 backed by direct-LAN Iroh :7781) exported as MANTLE_RUST_CACHE_CAS_ENDPOINT."
          | String
          | default
          = "http://127.0.0.1:7780",
        enable_gocache_prog
          | doc "Dynamically export GOCACHEPROG to mantle-gocache-prog in shell/fish/Nushell snippets when the binary is executable (fail-open)."
          | Bool
          | default
          = true,
        gocache_prog_bin
          | doc "Absolute path to the mantle-gocache-prog binary exported as GOCACHEPROG when executable."
          | String
          | default
          = "/run/current-system/sw/bin/mantle-gocache-prog",
        gocache_dir
          | doc "Shared Go compile cache directory used when writable; shell snippets fall back to per-user XDG cache when unprivileged."
          | String
          | default
          = "/var/cache/mantle-gocache",
        cc_cache_socket
          | doc "Absolute path to the mantle-cc-driver / compile-cache Unix-domain socket exported as MANTLE_CC_CACHE_SOCKET when active."
          | String
          | default
          = "/run/mantle-rust-cache/daemon.sock",
        rust_cache_async_shared_publish
          | doc "Enable non-blocking async shared-CAS publication (MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH=1) when mantle-rust-cache is active."
          | Bool
          | default
          = true,
        compile_slot_fairness
          | doc "Compile-slot scheduling fairness policy exported as MANTLE_COMPILE_SLOT_FAIRNESS ('fifo' or 'fewest-held')."
          | String
          | default
          = "fewest-held",
        chunk_affinity_enabled
          | doc "Enable chunk-affinity remote builder placement (MANTLE_CHUNK_AFFINITY_ENABLED=1) when mantle-rust-cache is active."
          | Bool
          | default
          = true,
      },
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let mantle_bin_path = "%{p."mantle-bin"}/bin/mantle" in
      let substituters_str = std.string.join " " cfg.substituters in
      let devshell_cache_urls_str = std.string.join " " cfg.devshell_cache_urls in
      let has_substituters = std.array.length cfg.substituters > 0 in
      let has_devshell_caches = std.array.length cfg.devshell_cache_urls > 0 in
      let has_remote_eval = cfg.remote_eval_host != "" in
      let async_shared_publish_flag = if cfg.rust_cache_async_shared_publish then "1" else "0" in
      let chunk_affinity_flag = if cfg.chunk_affinity_enabled then "1" else "0" in

      let devshell_toml = m%"
# Managed by OnixOS module onix-core/mantle-devshell. Do not edit manually.
schema_version = 1
gc_root_dir = %{toml_string cfg.gc_root_dir}
substituters = %{toml_string_array cfg.substituters}
devshell_cache_urls = %{toml_string_array cfg.devshell_cache_urls}
remote_eval_host = %{toml_string cfg.remote_eval_host}
enable_direnv_stdlib = %{toml_bool cfg.enable_direnv_stdlib}
enable_compat_shims = %{toml_bool cfg.enable_compat_shims}
compat_shim_dir = %{toml_string cfg.compat_shim_dir}

[rust_cache]
enabled = %{toml_bool cfg.enable_rust_cache_wrapper}
rustc_wrapper = %{toml_string cfg.rustc_wrapper_bin}
policy_file = %{toml_string cfg.rust_cache_policy_file}
socket_path = %{toml_string cfg.rust_cache_socket}
cas_endpoint = %{toml_string cfg.rust_cache_cas_endpoint}
async_shared_publish = %{toml_bool cfg.rust_cache_async_shared_publish}
compile_slot_fairness = %{toml_string cfg.compile_slot_fairness}
chunk_affinity_enabled = %{toml_bool cfg.chunk_affinity_enabled}

[cc_cache]
socket_path = %{toml_string cfg.cc_cache_socket}

[go_cache]
enabled = %{toml_bool cfg.enable_gocache_prog}
gocache_prog = %{toml_string cfg.gocache_prog_bin}
gocache_dir = %{toml_string cfg.gocache_dir}
"% in

      let direnv_stdlib_sh = m%"
# shellcheck shell=bash
# Managed by OnixOS module onix-core/mantle-devshell.
# System-wide transparent Mantle direnv stdlib (`use_mantle`, `use_flake`, `use_devenv`).
# Works on zero-Nix OnixOS hosts with no Nix daemon required.

_mantle_log_error() {
  if command -v log_error >/dev/null 2>&1; then
    log_error "$*"
  else
    printf '%s\n' "$*" >&2
  fi
}

_mantle_find_bin() {
  if [ -n "${MANTLE_BIN:-}" ] && [ -x "${MANTLE_BIN}" ]; then
    printf '%s\n' "${MANTLE_BIN}"
    return 0
  fi
  if [ -n "${HOME:-}" ] && [ -x "${HOME}/.local/bin/mantle" ]; then
    printf '%s\n' "${HOME}/.local/bin/mantle"
    return 0
  fi
  if [ -x %{sh_single_quote mantle_bin_path} ]; then
    printf '%s\n' %{sh_single_quote mantle_bin_path}
    return 0
  fi
  command -v mantle 2>/dev/null
}

_mantle_has_live_nix_daemon() {
  local sock="${MANTLE_NIX_DAEMON_SOCKET:-/nix/var/nix/daemon-socket/socket}"
  command -v nix >/dev/null 2>&1 && [ -S "$sock" ]
}

_mantle_extract_flake_shell_name() {
  local expr="${1:-}"
  case "$expr" in
    "" | -*)
      printf '%s\n' "default"
      return 0
      ;;
  esac
  case "$expr" in
    *#*)
      local frag="${expr#*#}"
      frag="${frag##*.}"
      if [ -n "$frag" ]; then
        printf '%s\n' "$frag"
        return 0
      fi
      ;;
  esac
  printf '%s\n' "default"
}

_mantle_watch_inputs() {
  if ! command -v watch_file >/dev/null 2>&1; then
    return 0
  fi
  local watched
  for watched in \
    mantle-devshell.ncl \
    crunch.ncl \
    crunch.lock \
    mantle-project.ncl \
    flake.lock \
    flake.nix \
    devenv.yaml \
    devenv.lock \
    devenv.nix; do
    if [ -f "$watched" ]; then
      watch_file "$watched"
    fi
  done
  if [ -e .devenv/profile ]; then
    watch_file .devenv/profile
  fi
  local lock_file
  for lock_file in .mantle/devshell-lock/*.json; do
    if [ -f "$lock_file" ]; then
      watch_file "$lock_file"
    fi
  done
}

_mantle_eval_fast_or_shell() {
  local mantle_bin="$1"
  shift

  local compat_args=()
  if [ -d /nix/store ]; then
    compat_args+=(--nix-compat)
  fi

  local arg
  local can_use_fast_direnv=1
  for arg in "$@"; do
    case "$arg" in
      --from-* | --profile | --profile=* | --with | --with=* | --no-hook | --strict-hooks)
        can_use_fast_direnv=0
        ;;
    esac
  done

  local mantle_env=""
  if [ "$can_use_fast_direnv" = "1" ]; then
    if mantle_env="$("$mantle_bin" "${compat_args[@]}" direnv export --format sh "$@" 2>/dev/null)" && [ -n "$mantle_env" ]; then
      eval "$mantle_env"
      return 0
    fi
  fi

  mantle_env="$("$mantle_bin" "${compat_args[@]}" shell --print-env sh "$@")" || return $?
  eval "$mantle_env"
}

use_mantle() {
  local mantle_bin
  if ! mantle_bin="$(_mantle_find_bin)" || [ -z "$mantle_bin" ]; then
    _mantle_log_error "use_mantle: 'mantle' binary not found"
    return 1
  fi

  _mantle_watch_inputs
%{if cfg.enable_rust_cache_wrapper then "  if [ -r /etc/profile.d/mantle-rust-cache.sh ]; then\n    # shellcheck disable=SC1091\n    . /etc/profile.d/mantle-rust-cache.sh\n  fi" else "  :"}
  _mantle_eval_fast_or_shell "$mantle_bin" "$@" || return $?
}

# Preserve any prior `use_flake` once without double-wrapping.
if [ -z "${_MANTLE_DIRENV_USE_FLAKE_WRAPPED:-}" ]; then
  if declare -F use_flake >/dev/null 2>&1 && ! declare -F _mantle_orig_use_flake >/dev/null 2>&1; then
    _mantle_orig_fn_def="$(declare -f use_flake)"
    eval "_mantle_orig_use_flake${_mantle_orig_fn_def#use_flake}"
    unset _mantle_orig_fn_def
  fi
  _MANTLE_DIRENV_USE_FLAKE_WRAPPED=1
fi

use_flake() {
  local shell_name
  shell_name="$(_mantle_extract_flake_shell_name "${1:-}")"

  local prefer_mantle=0
  if [ "${MANTLE_DIRENV_PREFER:-1}" = "1" ] || ! _mantle_has_live_nix_daemon; then
    prefer_mantle=1
  fi

  if [ "$prefer_mantle" = "0" ] && declare -F _mantle_orig_use_flake >/dev/null 2>&1; then
    _mantle_orig_use_flake "$@"
    return $?
  fi

  if command -v watch_file >/dev/null 2>&1; then
    watch_file flake.lock
    if [ -f flake.nix ]; then
      watch_file flake.nix
    fi
    watch_file ".mantle/devshell-lock/${shell_name}.json"
  fi

  if [ -f ".mantle/devshell-lock/${shell_name}.json" ]; then
    use_mantle --from-flake-lock ".mantle/devshell-lock/${shell_name}.json"
    return $?
  fi
  if [ -f mantle-devshell.ncl ] || [ -f crunch.ncl ] || [ -f mantle-project.ncl ]; then
    if [ "$shell_name" = "default" ]; then
      use_mantle
    else
      use_mantle "$shell_name"
    fi
    return $?
  fi
  if [ -f ".mantle/devshell-lock/devenv.json" ] || [ -d .devenv/profile ] || [ -f .devenv/print-dev-env.sh ]; then
    use_mantle --from-devenv .
    return $?
  fi
  if [ -f flake.lock ] || [ -f flake.nix ]; then
    if [ "$shell_name" = "default" ]; then
      use_mantle --auto
    else
      use_mantle --auto "$shell_name"
    fi
    return $?
  fi
  if _mantle_has_live_nix_daemon && declare -F _mantle_orig_use_flake >/dev/null 2>&1; then
    _mantle_orig_use_flake "$@"
    return $?
  fi

  _mantle_log_error "use_flake: no Mantle devShell lock, crunch.ncl, devenv profile, or live Nix daemon available"
  return 1
}

# Preserve any prior `use_devenv` once without double-wrapping.
if [ -z "${_MANTLE_DIRENV_USE_DEVENV_WRAPPED:-}" ]; then
  if declare -F use_devenv >/dev/null 2>&1 && ! declare -F _mantle_orig_use_devenv >/dev/null 2>&1; then
    _mantle_orig_fn_def="$(declare -f use_devenv)"
    eval "_mantle_orig_use_devenv${_mantle_orig_fn_def#use_devenv}"
    unset _mantle_orig_fn_def
  fi
  _MANTLE_DIRENV_USE_DEVENV_WRAPPED=1
fi

use_devenv() {
  if command -v watch_file >/dev/null 2>&1; then
    watch_file devenv.nix
    watch_file devenv.yaml
    watch_file devenv.lock
    watch_file .mantle/devshell-lock/devenv.json
    if [ -e .devenv/profile ]; then
      watch_file .devenv/profile
    fi
  fi

  if [ -f .mantle/devshell-lock/devenv.json ] || [ -d .devenv/profile ] || [ -f .devenv/print-dev-env.sh ]; then
    use_mantle --from-devenv .
    return $?
  fi
  if [ -f mantle-devshell.ncl ] || [ -f crunch.ncl ] || [ -f mantle-project.ncl ]; then
    use_mantle
    return $?
  fi
  if [ -f devenv.nix ]; then
    use_mantle --from-devenv .
    return $?
  fi
  if command -v devenv >/dev/null 2>&1 && _mantle_has_live_nix_daemon && declare -F _mantle_orig_use_devenv >/dev/null 2>&1; then
    _mantle_orig_use_devenv "$@"
    return $?
  fi

  _mantle_log_error "use_devenv: no .mantle/devshell-lock/devenv.json, .devenv/profile, crunch.ncl, or devenv.nix available"
  return 1
}
"% in

      let profile_lines =
        [
          "# Managed by OnixOS module onix-core/mantle-devshell. Do not edit manually.",
          "export MANTLE_DEVSHELL_CONFIG=\"${MANTLE_DEVSHELL_CONFIG:-/etc/mantle/devshell.toml}\"",
          "export MANTLE_DEVSHELL_GC_ROOT_DIR=\"${MANTLE_DEVSHELL_GC_ROOT_DIR:-%{cfg.gc_root_dir}}\"",
        ]
        @ (
          if has_substituters then
            ["export MANTLE_SUBSTITUTERS=\"${MANTLE_SUBSTITUTERS:-%{substituters_str}}\""]
          else
            []
        )
        @ (
          if has_devshell_caches then
            ["export MANTLE_DEVSHELL_CACHE_URLS=\"${MANTLE_DEVSHELL_CACHE_URLS:-%{devshell_cache_urls_str}}\""]
          else
            []
        )
        @ (
          if has_remote_eval then
            ["export MANTLE_REMOTE_EVAL_HOST=\"${MANTLE_REMOTE_EVAL_HOST:-%{cfg.remote_eval_host}}\""]
          else
            []
        )
      in
      let profile_sh = (std.string.join "\n" profile_lines) ++ "\n" in

      let fish_lines =
        [
          "# Managed by OnixOS module onix-core/mantle-devshell. Do not edit manually.",
          "if not set -q MANTLE_DEVSHELL_CONFIG; set -gx MANTLE_DEVSHELL_CONFIG /etc/mantle/devshell.toml; end",
          "if not set -q MANTLE_DEVSHELL_GC_ROOT_DIR; set -gx MANTLE_DEVSHELL_GC_ROOT_DIR %{sh_single_quote cfg.gc_root_dir}; end",
        ]
        @ (
          if has_substituters then
            ["if not set -q MANTLE_SUBSTITUTERS; set -gx MANTLE_SUBSTITUTERS %{sh_single_quote substituters_str}; end"]
          else
            []
        )
        @ (
          if has_devshell_caches then
            ["if not set -q MANTLE_DEVSHELL_CACHE_URLS; set -gx MANTLE_DEVSHELL_CACHE_URLS %{sh_single_quote devshell_cache_urls_str}; end"]
          else
            []
        )
        @ (
          if has_remote_eval then
            ["if not set -q MANTLE_REMOTE_EVAL_HOST; set -gx MANTLE_REMOTE_EVAL_HOST %{sh_single_quote cfg.remote_eval_host}; end"]
          else
            []
        )
      in
      let fish_conf = (std.string.join "\n" fish_lines) ++ "\n" in

      let compat_shims_json =
        std.serialize 'Json {
          schema = "onixos.mantle-compat-shims.v1",
          enabled = true,
          bin_dir = cfg.compat_shim_dir,
          mantle_bin = mantle_bin_path,
          shims = ["devenv", "nix", "nix-shell"],
          no_clobber = true,
        }
        ++ "\n"
      in

      let compat_setup_sh = m%"
#!%{p.bash}/bin/bash
set -euo pipefail

BIN_DIR=%{sh_single_quote cfg.compat_shim_dir}
GC_ROOT_DIR=%{sh_single_quote cfg.gc_root_dir}
MANTLE_BIN=%{sh_single_quote mantle_bin_path}

%{p.coreutils}/bin/mkdir -p "$BIN_DIR" "$GC_ROOT_DIR"

# Refuse to clobber any existing real Nix / devenv binaries that are not
# already marked as Mantle compat shims (`# mantle-compat-shim-v1`).
for shim in devenv nix nix-shell; do
  target="$BIN_DIR/$shim"
  if [ -e "$target" ] || [ -L "$target" ]; then
    if ! %{p.coreutils}/bin/head -n 5 "$target" 2>/dev/null | %{p.bash}/bin/bash -c 'while IFS= read -r line; do case "$line" in *"mantle-compat-shim-v1"*) exit 0;; esac; done; exit 1'; then
      printf 'mantle-devshell-setup: preserving existing non-Mantle binary at %s\n' "$target" >&2
      exit 0
    fi
  fi
done

exec "$MANTLE_BIN" compat install --bin-dir "$BIN_DIR"
"% in

      let rust_cache_env_file =
        std.string.join
          "\n"
          (
            [
              "# Managed by OnixOS module onix-core/mantle-devshell. Do not edit manually.",
              "# Polyglot Cargo/Go/CC compile-cache environment (127.0.0.1:7780 backed by direct-LAN Iroh :7781).",
              "RUSTC_WRAPPER=%{cfg.rustc_wrapper_bin}",
              "MANTLE_RUST_CACHE_POLICY=%{cfg.rust_cache_policy_file}",
              "KILN_MANTLE_RUST_CACHE_SOCKET=%{cfg.rust_cache_socket}",
              "MANTLE_RUST_CACHE_CAS_ENDPOINT=%{cfg.rust_cache_cas_endpoint}",
              "MANTLE_CC_CACHE_SOCKET=%{cfg.cc_cache_socket}",
              "MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH=%{async_shared_publish_flag}",
              "MANTLE_COMPILE_SLOT_FAIRNESS=%{cfg.compile_slot_fairness}",
              "MANTLE_CHUNK_AFFINITY_ENABLED=%{chunk_affinity_flag}",
            ]
            @ (
              if cfg.enable_gocache_prog then
                [
                  "GOCACHEPROG=%{cfg.gocache_prog_bin}",
                  "MANTLE_GOCACHE_DIR=%{cfg.gocache_dir}",
                ]
              else
                []
            )
          )
        ++ "\n"
      in

      let gocache_profile_sh_snippet =
        if cfg.enable_gocache_prog then
          "\n"
          ++ m%"
if [ -z "${GOCACHEPROG+x}" ] \
  && [ -x %{sh_single_quote cfg.gocache_prog_bin} ]; then
  export GOCACHEPROG=%{sh_single_quote cfg.gocache_prog_bin}
  if [ -z "${MANTLE_GOCACHE_DIR+x}" ]; then
    if [ -d %{sh_single_quote cfg.gocache_dir} ] && [ -w %{sh_single_quote cfg.gocache_dir} ]; then
      export MANTLE_GOCACHE_DIR=%{sh_single_quote cfg.gocache_dir}
    elif [ -n "${XDG_CACHE_HOME:-}" ]; then
      export MANTLE_GOCACHE_DIR="${XDG_CACHE_HOME}/mantle/gocache"
    elif [ -n "${HOME:-}" ]; then
      export MANTLE_GOCACHE_DIR="${HOME}/.cache/mantle/gocache"
    fi
  fi
fi
"%
        else
          ""
      in

      let rust_cache_profile_sh =
        m%"
# Managed by OnixOS module onix-core/mantle-devshell. Do not edit manually.
# Automatically share compiled Rust, Go, and C/C++ artifacts across the fleet through
# mantle-rust-cache (127.0.0.1:7780 + direct-LAN Iroh :7781), mantle-gocache-prog,
# and mantle-cc-driver.
export MANTLE_RUST_CACHE_POLICY="${MANTLE_RUST_CACHE_POLICY:-%{cfg.rust_cache_policy_file}}"
export KILN_MANTLE_RUST_CACHE_SOCKET="${KILN_MANTLE_RUST_CACHE_SOCKET:-%{cfg.rust_cache_socket}}"
export MANTLE_RUST_CACHE_CAS_ENDPOINT="${MANTLE_RUST_CACHE_CAS_ENDPOINT:-%{cfg.rust_cache_cas_endpoint}}"
if [ -x %{sh_single_quote cfg.rustc_wrapper_bin} ] \
  && [ -r "${MANTLE_RUST_CACHE_POLICY}" ] \
  && [ -S "${KILN_MANTLE_RUST_CACHE_SOCKET}" ]; then
  if [ -z "${RUSTC_WRAPPER+x}" ]; then
    export RUSTC_WRAPPER=%{sh_single_quote cfg.rustc_wrapper_bin}
  fi
  if [ -z "${MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH+x}" ]; then
    export MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH=%{async_shared_publish_flag}
  fi
  if [ -z "${MANTLE_COMPILE_SLOT_FAIRNESS+x}" ]; then
    export MANTLE_COMPILE_SLOT_FAIRNESS=%{sh_single_quote cfg.compile_slot_fairness}
  fi
  if [ -z "${MANTLE_CHUNK_AFFINITY_ENABLED+x}" ]; then
    export MANTLE_CHUNK_AFFINITY_ENABLED=%{chunk_affinity_flag}
  fi
fi
if [ -z "${MANTLE_CC_CACHE_SOCKET+x}" ] \
  && [ -S %{sh_single_quote cfg.cc_cache_socket} ]; then
  export MANTLE_CC_CACHE_SOCKET=%{sh_single_quote cfg.cc_cache_socket}
fi
"%
        ++ gocache_profile_sh_snippet
        ++ "\n"
      in

      let gocache_fish_snippet =
        if cfg.enable_gocache_prog then
          "\n"
          ++ m%"
if not set -q GOCACHEPROG; and test -x %{sh_single_quote cfg.gocache_prog_bin}
  set -gx GOCACHEPROG %{sh_single_quote cfg.gocache_prog_bin}
  if not set -q MANTLE_GOCACHE_DIR
    if test -d %{sh_single_quote cfg.gocache_dir}; and test -w %{sh_single_quote cfg.gocache_dir}
      set -gx MANTLE_GOCACHE_DIR %{sh_single_quote cfg.gocache_dir}
    else if set -q XDG_CACHE_HOME; and test -n "$XDG_CACHE_HOME"
      set -gx MANTLE_GOCACHE_DIR "$XDG_CACHE_HOME/mantle/gocache"
    else if set -q HOME; and test -n "$HOME"
      set -gx MANTLE_GOCACHE_DIR "$HOME/.cache/mantle/gocache"
    end
  end
end
"%
        else
          ""
      in

      let rust_cache_fish_conf =
        m%"
# Managed by OnixOS module onix-core/mantle-devshell. Do not edit manually.
# Automatically share compiled Rust, Go, and C/C++ artifacts across the fleet through
# mantle-rust-cache (127.0.0.1:7780 + direct-LAN Iroh :7781), mantle-gocache-prog,
# and mantle-cc-driver.
if not set -q MANTLE_RUST_CACHE_POLICY; set -gx MANTLE_RUST_CACHE_POLICY %{sh_single_quote cfg.rust_cache_policy_file}; end
if not set -q KILN_MANTLE_RUST_CACHE_SOCKET; set -gx KILN_MANTLE_RUST_CACHE_SOCKET %{sh_single_quote cfg.rust_cache_socket}; end
if not set -q MANTLE_RUST_CACHE_CAS_ENDPOINT; set -gx MANTLE_RUST_CACHE_CAS_ENDPOINT %{sh_single_quote cfg.rust_cache_cas_endpoint}; end
if test -x %{sh_single_quote cfg.rustc_wrapper_bin}; and test -r "$MANTLE_RUST_CACHE_POLICY"; and test -S "$KILN_MANTLE_RUST_CACHE_SOCKET"
  if not set -q RUSTC_WRAPPER
    set -gx RUSTC_WRAPPER %{sh_single_quote cfg.rustc_wrapper_bin}
  end
  if not set -q MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH
    set -gx MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH %{async_shared_publish_flag}
  end
  if not set -q MANTLE_COMPILE_SLOT_FAIRNESS
    set -gx MANTLE_COMPILE_SLOT_FAIRNESS %{sh_single_quote cfg.compile_slot_fairness}
  end
  if not set -q MANTLE_CHUNK_AFFINITY_ENABLED
    set -gx MANTLE_CHUNK_AFFINITY_ENABLED %{chunk_affinity_flag}
  end
end
if not set -q MANTLE_CC_CACHE_SOCKET; and test -S %{sh_single_quote cfg.cc_cache_socket}
  set -gx MANTLE_CC_CACHE_SOCKET %{sh_single_quote cfg.cc_cache_socket}
end
"%
        ++ gocache_fish_snippet
        ++ "\n"
      in

      let gocache_nu_snippet =
        if cfg.enable_gocache_prog then
          "\n"
          ++ m%"
  let gocache_prog = %{toml_string cfg.gocache_prog_bin}
  let gocache_exec = (try {
    ($gocache_prog | path exists) and ((ls -D -l ($gocache_prog | path expand) | get 0.mode) | str contains "x")
  } catch { false })
  if ("GOCACHEPROG" not-in $env) and $gocache_exec {
    $env.GOCACHEPROG = $gocache_prog
    if ("MANTLE_GOCACHE_DIR" not-in $env) {
      let default_gocache_dir = %{toml_string cfg.gocache_dir}
      let dir_writable = (try {
        if ($default_gocache_dir | path exists) and (($default_gocache_dir | path type) == "dir") {
          let probe = ($default_gocache_dir | path join $".mantle-gocache-probe-($nu.pid)")
          "" | save -f $probe
          rm -f $probe
          true
        } else {
          false
        }
      } catch { false })
      if $dir_writable {
        $env.MANTLE_GOCACHE_DIR = $default_gocache_dir
      } else if (($env.XDG_CACHE_HOME? | default "") | is-not-empty) {
        $env.MANTLE_GOCACHE_DIR = ($env.XDG_CACHE_HOME | path join "mantle" "gocache")
      } else if (($env.HOME? | default "") | is-not-empty) {
        $env.MANTLE_GOCACHE_DIR = ($env.HOME | path join ".cache" "mantle" "gocache")
      }
    }
  }
"%
        else
          ""
      in

      let rust_cache_nu =
        m%"
# Managed by OnixOS module onix-core/mantle-devshell. Do not edit manually.
# Source with `use /etc/mantle/rust-cache-env.nu` to share Cargo, Go, and C/C++ builds
# through mantle-rust-cache (127.0.0.1:7780 + direct-LAN Iroh :7781), mantle-gocache-prog,
# and mantle-cc-driver.
export-env {
  if ("MANTLE_RUST_CACHE_POLICY" not-in $env) {
    $env.MANTLE_RUST_CACHE_POLICY = %{toml_string cfg.rust_cache_policy_file}
  }
  if ("KILN_MANTLE_RUST_CACHE_SOCKET" not-in $env) {
    $env.KILN_MANTLE_RUST_CACHE_SOCKET = %{toml_string cfg.rust_cache_socket}
  }
  if ("MANTLE_RUST_CACHE_CAS_ENDPOINT" not-in $env) {
    $env.MANTLE_RUST_CACHE_CAS_ENDPOINT = %{toml_string cfg.rust_cache_cas_endpoint}
  }
  let wrapper = %{toml_string cfg.rustc_wrapper_bin}
  let wrapper_exec = (try {
    ($wrapper | path exists) and ((ls -D -l ($wrapper | path expand) | get 0.mode) | str contains "x")
  } catch { false })
  let sock_active = (try { ($env.KILN_MANTLE_RUST_CACHE_SOCKET | path type) == "socket" } catch { false })
  if $wrapper_exec and ($env.MANTLE_RUST_CACHE_POLICY | path exists) and $sock_active {
    if ("RUSTC_WRAPPER" not-in $env) {
      $env.RUSTC_WRAPPER = $wrapper
    }
    if ("MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH" not-in $env) {
      $env.MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH = %{toml_string async_shared_publish_flag}
    }
    if ("MANTLE_COMPILE_SLOT_FAIRNESS" not-in $env) {
      $env.MANTLE_COMPILE_SLOT_FAIRNESS = %{toml_string cfg.compile_slot_fairness}
    }
    if ("MANTLE_CHUNK_AFFINITY_ENABLED" not-in $env) {
      $env.MANTLE_CHUNK_AFFINITY_ENABLED = %{toml_string chunk_affinity_flag}
    }
  }
  let cc_sock = %{toml_string cfg.cc_cache_socket}
  let cc_sock_active = (try { ($cc_sock | path type) == "socket" } catch { false })
  if ("MANTLE_CC_CACHE_SOCKET" not-in $env) and $cc_sock_active {
    $env.MANTLE_CC_CACHE_SOCKET = $cc_sock
  }
"%
        ++ gocache_nu_snippet
        ++ "\n}\n"
      in

      let rust_cache_files =
        if cfg.enable_rust_cache_wrapper then
          {
            "mantle/rust-cache.env" = {
              mode = "0644",
              text = rust_cache_env_file,
            },
            "mantle/rust-cache-env.nu" = {
              mode = "0644",
              text = rust_cache_nu,
            },
            "profile.d/mantle-rust-cache.sh" = {
              mode = "0644",
              text = rust_cache_profile_sh,
            },
            "fish/conf.d/mantle-rust-cache.fish" = {
              mode = "0644",
              text = rust_cache_fish_conf,
            },
          }
        else
          {}
      in

      let direnv_files =
        if cfg.enable_direnv_stdlib then
          {
            "direnv/lib/zz-mantle-direnv.sh" = {
              mode = "0644",
              text = direnv_stdlib_sh,
            },
            "profile.d/mantle-devshell.sh" = {
              mode = "0644",
              text = profile_sh,
            },
            "fish/conf.d/mantle-devshell.fish" = {
              mode = "0644",
              text = fish_conf,
            },
          }
        else
          {}
      in

      let compat_files =
        if cfg.enable_compat_shims then
          {
            "mantle/compat-shims.json" = {
              mode = "0644",
              text = compat_shims_json,
            },
            "onixos/mantle-devshell-setup.sh" = {
              mode = "0755",
              text = compat_setup_sh,
            },
          }
        else
          {}
      in

      let compat_units =
        if cfg.enable_compat_shims then
          {
            "mantle-devshell-setup.service" = {
              sections = {
                Unit = {
                  Description = "Install idempotent zero-Nix Mantle devShell compatibility shims",
                  After = "local-fs.target",
                },
                Service = {
                  Type = "oneshot",
                  RemainAfterExit = "yes",
                  ExecStart = "%{p.bash}/bin/bash /etc/onixos/mantle-devshell-setup.sh",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectSystem = "strict",
                  ReadWritePaths = [cfg.compat_shim_dir, cfg.gc_root_dir],
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in

      let env_exports =
        {
          MANTLE_DEVSHELL_CONFIG = "/etc/mantle/devshell.toml",
          MANTLE_DEVSHELL_GC_ROOT_DIR = cfg.gc_root_dir,
        }
        & (if has_substituters then { MANTLE_SUBSTITUTERS = substituters_str } else {})
        & (if has_devshell_caches then { MANTLE_DEVSHELL_CACHE_URLS = devshell_cache_urls_str } else {})
        & (if has_remote_eval then { MANTLE_REMOTE_EVAL_HOST = cfg.remote_eval_host } else {})
        & (
          if cfg.enable_rust_cache_wrapper then
            # Intentionally do NOT set RUSTC_WRAPPER unconditionally in host.environment
            # (/etc/pam/environment): mantle-rustc-wrapper is packaged separately from
            # mantle-bin, so only the guarded profile/fish/nu snippets export RUSTC_WRAPPER
            # once the wrapper binary is executable, policy is readable, and daemon socket is up.
            {
              MANTLE_RUST_CACHE_POLICY = cfg.rust_cache_policy_file,
              KILN_MANTLE_RUST_CACHE_SOCKET = cfg.rust_cache_socket,
              MANTLE_RUST_CACHE_CAS_ENDPOINT = cfg.rust_cache_cas_endpoint,
            }
          else
            {}
        )
      in

      {
        output.host = {
          packages =
            [p."mantle-bin"]
            @ (if cfg.enable_direnv_stdlib then [p.direnv] else []),
          environment = env_exports,
          tmpfiles =
            ["d %{cfg.gc_root_dir} 0775 root wheel -"]
            @ (if cfg.enable_gocache_prog then ["d %{cfg.gocache_dir} 0775 root wheel -"] else [])
            @ (if cfg.enable_compat_shims then ["d %{cfg.compat_shim_dir} 0755 root root -"] else []),
          files =
            {
              "mantle/devshell.toml" = {
                mode = "0644",
                text = devshell_toml,
              },
            }
            & direnv_files
            & rust_cache_files
            & compat_files,
          units = compat_units,
        },
      },

    tests | not_exported =
      let defaults = interface.roles.default in
      let mock_packages =
        interface.packages
        |> std.array.map (fun name => { field = name, value = "/nix/store/00000000000000000000000000000000-%{name}" })
        |> std.record.from_array
      in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "mantle-devshell",
              role_name = 'default,
              instance_name = "mantle-devshell",
              machine_name = "aspen3",
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let sample = run {} in
      let with_shims =
        run {
          enable_compat_shims = true,
          compat_shim_dir = "/usr/local/bin",
          substituters = ["https://cache.nixos.org", "http://192.168.1.252:7780"],
          devshell_cache_urls = ["http://192.168.1.252:7780"],
          remote_eval_host = "brittonr@britton-desktop",
          gc_root_dir = "/var/lib/mantle/gcroots/custom",
        }
      in
      let minimal =
        run {
          enable_direnv_stdlib = false,
          enable_compat_shims = false,
        }
      in
      let no_rust_cache =
        run {
          enable_rust_cache_wrapper = false,
        }
      in
      let custom_polyglot =
        run {
          enable_gocache_prog = false,
          cc_cache_socket = "/run/mantle-cc/daemon.sock",
          rust_cache_async_shared_publish = false,
          compile_slot_fairness = "fifo",
          chunk_affinity_enabled = false,
        }
      in
      let shims_manifest = std.deserialize 'Json with_shims.files."mantle/compat-shims.json".text in
      let has_nix_pkg = fun pkg_name =>
        pkg_name == "nix"
        || pkg_name == "nix-store"
        || std.string.is_match "^nix($|[-_])|[-_]nix$" pkg_name
      in
      let base_valid_cfg = {
        enable_direnv_stdlib = true,
        enable_compat_shims = false,
        compat_shim_dir = "/usr/local/bin",
        substituters = ["https://cache.nixos.org"],
        devshell_cache_urls = [],
        remote_eval_host = "",
        gc_root_dir = "/var/lib/mantle/gcroots/devshells",
        enable_rust_cache_wrapper = true,
        rustc_wrapper_bin = "/run/current-system/sw/bin/mantle-rustc-wrapper",
        rust_cache_policy_file = "/etc/kiln/mantle-rust-cache-policy.json",
        rust_cache_socket = "/run/mantle-rust-cache/daemon.sock",
        rust_cache_cas_endpoint = "http://127.0.0.1:7780",
        enable_gocache_prog = true,
        gocache_prog_bin = "/run/current-system/sw/bin/mantle-gocache-prog",
        gocache_dir = "/var/cache/mantle-gocache",
        cc_cache_socket = "/run/mantle-rust-cache/daemon.sock",
        rust_cache_async_shared_publish = true,
        compile_slot_fairness = "fewest-held",
        chunk_affinity_enabled = true,
      }
      in
      [
        # Zero-Nix invariant: no nix or nix-store packages declared
        !(std.array.any has_nix_pkg interface.packages),
        # Default configuration: direnv stdlib + profile.d + devshell.toml + guarded rust-cache wrapper, no compat shims unit
        sample.packages == [mock_packages."mantle-bin", mock_packages.direnv],
        sample.environment.MANTLE_SUBSTITUTERS == "https://cache.nixos.org",
        sample.environment.MANTLE_DEVSHELL_GC_ROOT_DIR == "/var/lib/mantle/gcroots/devshells",
        !(std.record.has_field "RUSTC_WRAPPER" sample.environment),
        !(std.record.has_field "GOCACHEPROG" sample.environment),
        sample.environment.MANTLE_RUST_CACHE_POLICY == "/etc/kiln/mantle-rust-cache-policy.json",
        sample.environment.KILN_MANTLE_RUST_CACHE_SOCKET == "/run/mantle-rust-cache/daemon.sock",
        sample.environment.MANTLE_RUST_CACHE_CAS_ENDPOINT == "http://127.0.0.1:7780",
        !(std.record.has_field "MANTLE_DEVSHELL_CACHE_URLS" sample.environment),
        !(std.record.has_field "MANTLE_REMOTE_EVAL_HOST" sample.environment),
        std.record.has_field "mantle/devshell.toml" sample.files,
        std.record.has_field "direnv/lib/zz-mantle-direnv.sh" sample.files,
        std.record.has_field "profile.d/mantle-devshell.sh" sample.files,
        std.record.has_field "fish/conf.d/mantle-devshell.fish" sample.files,
        std.record.has_field "mantle/rust-cache.env" sample.files,
        std.record.has_field "mantle/rust-cache-env.nu" sample.files,
        std.record.has_field "profile.d/mantle-rust-cache.sh" sample.files,
        std.record.has_field "fish/conf.d/mantle-rust-cache.fish" sample.files,
        !(std.record.has_field "mantle/compat-shims.json" sample.files),
        !(std.record.has_field "mantle-devshell-setup.service" sample.units),
        std.string.contains "substituters = [\"https://cache.nixos.org\"]" sample.files."mantle/devshell.toml".text,
        std.string.contains "devshell_cache_urls = []" sample.files."mantle/devshell.toml".text,
        std.string.contains "remote_eval_host = \"\"" sample.files."mantle/devshell.toml".text,
        std.string.contains "gc_root_dir = \"/var/lib/mantle/gcroots/devshells\"" sample.files."mantle/devshell.toml".text,
        std.string.contains "[rust_cache]" sample.files."mantle/devshell.toml".text,
        std.string.contains "enabled = true" sample.files."mantle/devshell.toml".text,
        std.string.contains "rustc_wrapper = \"/run/current-system/sw/bin/mantle-rustc-wrapper\"" sample.files."mantle/devshell.toml".text,
        std.string.contains "cas_endpoint = \"http://127.0.0.1:7780\"" sample.files."mantle/devshell.toml".text,
        std.string.contains "async_shared_publish = true" sample.files."mantle/devshell.toml".text,
        std.string.contains "compile_slot_fairness = \"fewest-held\"" sample.files."mantle/devshell.toml".text,
        std.string.contains "chunk_affinity_enabled = true" sample.files."mantle/devshell.toml".text,
        std.string.contains "[cc_cache]" sample.files."mantle/devshell.toml".text,
        std.string.contains "[go_cache]" sample.files."mantle/devshell.toml".text,
        std.string.contains "gocache_prog = \"/run/current-system/sw/bin/mantle-gocache-prog\"" sample.files."mantle/devshell.toml".text,
        std.string.contains "gocache_dir = \"/var/cache/mantle-gocache\"" sample.files."mantle/devshell.toml".text,
        std.string.contains "RUSTC_WRAPPER=/run/current-system/sw/bin/mantle-rustc-wrapper" sample.files."mantle/rust-cache.env".text,
        std.string.contains "MANTLE_RUST_CACHE_POLICY=/etc/kiln/mantle-rust-cache-policy.json" sample.files."mantle/rust-cache.env".text,
        std.string.contains "KILN_MANTLE_RUST_CACHE_SOCKET=/run/mantle-rust-cache/daemon.sock" sample.files."mantle/rust-cache.env".text,
        std.string.contains "MANTLE_RUST_CACHE_CAS_ENDPOINT=http://127.0.0.1:7780" sample.files."mantle/rust-cache.env".text,
        std.string.contains "MANTLE_CC_CACHE_SOCKET=/run/mantle-rust-cache/daemon.sock" sample.files."mantle/rust-cache.env".text,
        std.string.contains "MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH=1" sample.files."mantle/rust-cache.env".text,
        std.string.contains "MANTLE_COMPILE_SLOT_FAIRNESS=fewest-held" sample.files."mantle/rust-cache.env".text,
        std.string.contains "MANTLE_CHUNK_AFFINITY_ENABLED=1" sample.files."mantle/rust-cache.env".text,
        std.string.contains "GOCACHEPROG=/run/current-system/sw/bin/mantle-gocache-prog" sample.files."mantle/rust-cache.env".text,
        std.string.contains "export RUSTC_WRAPPER='/run/current-system/sw/bin/mantle-rustc-wrapper'" sample.files."profile.d/mantle-rust-cache.sh".text,
        std.string.contains "export MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH=1" sample.files."profile.d/mantle-rust-cache.sh".text,
        std.string.contains "export MANTLE_COMPILE_SLOT_FAIRNESS='fewest-held'" sample.files."profile.d/mantle-rust-cache.sh".text,
        std.string.contains "export MANTLE_CHUNK_AFFINITY_ENABLED=1" sample.files."profile.d/mantle-rust-cache.sh".text,
        std.string.contains "export MANTLE_CC_CACHE_SOCKET='/run/mantle-rust-cache/daemon.sock'" sample.files."profile.d/mantle-rust-cache.sh".text,
        std.string.contains "export GOCACHEPROG='/run/current-system/sw/bin/mantle-gocache-prog'" sample.files."profile.d/mantle-rust-cache.sh".text,
        std.string.contains "XDG_CACHE_HOME" sample.files."profile.d/mantle-rust-cache.sh".text,
        std.string.contains "set -gx RUSTC_WRAPPER '/run/current-system/sw/bin/mantle-rustc-wrapper'" sample.files."fish/conf.d/mantle-rust-cache.fish".text,
        std.string.contains "set -gx MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH 1" sample.files."fish/conf.d/mantle-rust-cache.fish".text,
        std.string.contains "set -gx MANTLE_COMPILE_SLOT_FAIRNESS 'fewest-held'" sample.files."fish/conf.d/mantle-rust-cache.fish".text,
        std.string.contains "set -gx MANTLE_CHUNK_AFFINITY_ENABLED 1" sample.files."fish/conf.d/mantle-rust-cache.fish".text,
        std.string.contains "set -gx MANTLE_CC_CACHE_SOCKET '/run/mantle-rust-cache/daemon.sock'" sample.files."fish/conf.d/mantle-rust-cache.fish".text,
        std.string.contains "set -gx GOCACHEPROG '/run/current-system/sw/bin/mantle-gocache-prog'" sample.files."fish/conf.d/mantle-rust-cache.fish".text,
        std.string.contains "XDG_CACHE_HOME" sample.files."fish/conf.d/mantle-rust-cache.fish".text,
        std.string.contains "$env.RUSTC_WRAPPER = $wrapper" sample.files."mantle/rust-cache-env.nu".text,
        std.string.contains "$env.MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH = \"1\"" sample.files."mantle/rust-cache-env.nu".text,
        std.string.contains "$env.MANTLE_COMPILE_SLOT_FAIRNESS = \"fewest-held\"" sample.files."mantle/rust-cache-env.nu".text,
        std.string.contains "$env.MANTLE_CHUNK_AFFINITY_ENABLED = \"1\"" sample.files."mantle/rust-cache-env.nu".text,
        std.string.contains "$env.MANTLE_CC_CACHE_SOCKET = $cc_sock" sample.files."mantle/rust-cache-env.nu".text,
        std.string.contains "$env.GOCACHEPROG = $gocache_prog" sample.files."mantle/rust-cache-env.nu".text,
        std.string.contains "XDG_CACHE_HOME" sample.files."mantle/rust-cache-env.nu".text,
        std.string.contains ". /etc/profile.d/mantle-rust-cache.sh" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "use_mantle()" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "use_flake()" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "use_devenv()" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "direnv export --format sh" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "shell --print-env sh" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "export MANTLE_SUBSTITUTERS=" sample.files."profile.d/mantle-devshell.sh".text,
        !(std.string.contains "MANTLE_DEVSHELL_CACHE_URLS" sample.files."profile.d/mantle-devshell.sh".text),
        !(std.string.contains "MANTLE_REMOTE_EVAL_HOST" sample.files."profile.d/mantle-devshell.sh".text),
        std.array.elem "d /var/lib/mantle/gcroots/devshells 0775 root wheel -" sample.tmpfiles,
        std.array.elem "d /var/cache/mantle-gocache 0775 root wheel -" sample.tmpfiles,
        # Custom polyglot overrides: GOCACHEPROG disabled, fifo fairness, async publish & chunk affinity off, custom cc socket
        !(std.string.contains "GOCACHEPROG" custom_polyglot.files."profile.d/mantle-rust-cache.sh".text),
        !(std.string.contains "GOCACHEPROG" custom_polyglot.files."fish/conf.d/mantle-rust-cache.fish".text),
        !(std.string.contains "GOCACHEPROG" custom_polyglot.files."mantle/rust-cache-env.nu".text),
        !(std.string.contains "GOCACHEPROG" custom_polyglot.files."mantle/rust-cache.env".text),
        !(std.array.elem "d /var/cache/mantle-gocache 0775 root wheel -" custom_polyglot.tmpfiles),
        std.string.contains "export MANTLE_COMPILE_SLOT_FAIRNESS='fifo'" custom_polyglot.files."profile.d/mantle-rust-cache.sh".text,
        std.string.contains "export MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH=0" custom_polyglot.files."profile.d/mantle-rust-cache.sh".text,
        std.string.contains "export MANTLE_CHUNK_AFFINITY_ENABLED=0" custom_polyglot.files."profile.d/mantle-rust-cache.sh".text,
        std.string.contains "export MANTLE_CC_CACHE_SOCKET='/run/mantle-cc/daemon.sock'" custom_polyglot.files."profile.d/mantle-rust-cache.sh".text,
        std.string.contains "compile_slot_fairness = \"fifo\"" custom_polyglot.files."mantle/devshell.toml".text,
        std.string.contains "async_shared_publish = false" custom_polyglot.files."mantle/devshell.toml".text,
        std.string.contains "chunk_affinity_enabled = false" custom_polyglot.files."mantle/devshell.toml".text,
        # Rust-cache wrapper disabled: omits RUSTC_WRAPPER env & rust-cache helper snippets
        !(std.record.has_field "RUSTC_WRAPPER" no_rust_cache.environment),
        !(std.record.has_field "MANTLE_RUST_CACHE_POLICY" no_rust_cache.environment),
        !(std.record.has_field "KILN_MANTLE_RUST_CACHE_SOCKET" no_rust_cache.environment),
        !(std.record.has_field "MANTLE_RUST_CACHE_CAS_ENDPOINT" no_rust_cache.environment),
        !(std.record.has_field "mantle/rust-cache.env" no_rust_cache.files),
        !(std.record.has_field "mantle/rust-cache-env.nu" no_rust_cache.files),
        !(std.record.has_field "profile.d/mantle-rust-cache.sh" no_rust_cache.files),
        !(std.record.has_field "fish/conf.d/mantle-rust-cache.fish" no_rust_cache.files),
        std.string.contains "enabled = false" no_rust_cache.files."mantle/devshell.toml".text,
        !(std.string.contains "mantle-rust-cache.sh" no_rust_cache.files."direnv/lib/zz-mantle-direnv.sh".text),
        # Compat shims enabled + full cache/remote-eval configuration
        shims_manifest.schema == "onixos.mantle-compat-shims.v1",
        shims_manifest.enabled == true,
        shims_manifest.bin_dir == "/usr/local/bin",
        shims_manifest.shims == ["devenv", "nix", "nix-shell"],
        shims_manifest.no_clobber == true,
        std.record.has_field "mantle-devshell-setup.service" with_shims.units,
        with_shims.units."mantle-devshell-setup.service".sections.Service.Type == "oneshot",
        with_shims.units."mantle-devshell-setup.service".sections.Service.RemainAfterExit == "yes",
        with_shims.units."mantle-devshell-setup.service".wanted_by == ["multi-user.target"],
        std.string.contains "compat install --bin-dir \"$BIN_DIR\"" with_shims.files."onixos/mantle-devshell-setup.sh".text,
        !(std.string.contains "--force" with_shims.files."onixos/mantle-devshell-setup.sh".text),
        with_shims.environment.MANTLE_SUBSTITUTERS == "https://cache.nixos.org http://192.168.1.252:7780",
        with_shims.environment.MANTLE_DEVSHELL_CACHE_URLS == "http://192.168.1.252:7780",
        with_shims.environment.MANTLE_REMOTE_EVAL_HOST == "brittonr@britton-desktop",
        std.string.contains "export MANTLE_DEVSHELL_CACHE_URLS=" with_shims.files."profile.d/mantle-devshell.sh".text,
        std.string.contains "export MANTLE_REMOTE_EVAL_HOST=" with_shims.files."profile.d/mantle-devshell.sh".text,
        std.string.contains "gc_root_dir = \"/var/lib/mantle/gcroots/custom\"" with_shims.files."mantle/devshell.toml".text,
        # Direnv stdlib disabled: keeps mantle-bin + devshell.toml, omits direnv & profile hooks
        minimal.packages == [mock_packages."mantle-bin"],
        !(std.record.has_field "direnv/lib/zz-mantle-direnv.sh" minimal.files),
        !(std.record.has_field "profile.d/mantle-devshell.sh" minimal.files),
        !(std.record.has_field "fish/conf.d/mantle-devshell.fish" minimal.files),
        std.record.has_field "mantle/devshell.toml" minimal.files,
        # Validator positive & negative checks (including polyglot compile-cache paths, fairness, & zero-CGNAT URL enforcement)
        onix.testing.assert_ok (_validate_settings_impl base_valid_cfg),
        onix.testing.assert_ok (_validate_settings_impl (base_valid_cfg & { compile_slot_fairness | force = "fifo" })),
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { gc_root_dir | force = "relative/path" })) "gc_root_dir",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { gc_root_dir | force = "/var/lib/../etc" })) "gc_root_dir",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { compat_shim_dir | force = "/" })) "compat_shim_dir",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { rustc_wrapper_bin | force = "mantle-rustc-wrapper" })) "rustc_wrapper_bin",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { rust_cache_policy_file | force = "/etc/../shadow" })) "rust_cache_policy_file",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { rust_cache_socket | force = "/" })) "rust_cache_socket",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { gocache_prog_bin | force = "mantle-gocache-prog" })) "gocache_prog_bin",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { gocache_dir | force = "/var/cache/../tmp" })) "gocache_dir",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { cc_cache_socket | force = "/" })) "cc_cache_socket",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { compile_slot_fairness | force = "random" })) "compile_slot_fairness",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { rust_cache_cas_endpoint | force = "http://100.106.23.67:7780" })) "rust_cache_cas_endpoint",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { rust_cache_cas_endpoint | force = "http://aspen1.tail1234.ts.net:7780" })) "rust_cache_cas_endpoint",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { substituters | force = ["not-a-url"] })) "substituters",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { substituters | force = ["http://100.100.103.95:5000"] })) "substituters",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { substituters | force = ["https://aspen1.tail1234.ts.net:5000"] })) "substituters",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { devshell_cache_urls | force = ["http://bad url"] })) "devshell_cache_urls",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { devshell_cache_urls | force = ["http://100.100.103.95:39400"] })) "devshell_cache_urls",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { devshell_cache_urls | force = ["http://aspen1.tail1234.ts.net:39400"] })) "devshell_cache_urls",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { remote_eval_host | force = "host; rm -rf /" })) "remote_eval_host",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
