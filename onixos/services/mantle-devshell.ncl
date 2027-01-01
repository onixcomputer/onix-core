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
#     Iroh `:7781`) in host environment (for merge parity with `mantle-fleet`), and installs
#     guarded shell/fish/Nushell helper snippets (`/etc/profile.d/mantle-rust-cache.sh`,
#     `/etc/fish/conf.d/mantle-rust-cache.fish`, `/etc/mantle/rust-cache-env.nu`, plus
#     opt-in `/etc/mantle/rust-cache.env`) that dynamically export ONLY live client vars
#     (`MANTLE_RUST_CACHE_POLICY`, `RUSTC_WRAPPER` gated on the `socket_path` declared in
#     `MANTLE_RUST_CACHE_POLICY`, and per-UID `GOCACHEPROG` / `MANTLE_GOCACHE_DIR`).
#   - Optional (`enable_compat_shims = true`) `/etc/mantle/compat-shims.json` +
#     idempotent pure-Nushell `mantle-devshell-setup.service` oneshot installing drop-in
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
    && std.array.elem mode ["fewest-held", "round-robin"]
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
    else if !(cfg.gocache_dir == "" || is_valid_abs_dir cfg.gocache_dir) then
      'Error {
        message = "mantle-devshell: gocache_dir must be empty (per-UID XDG cache default) or a safe non-root per-user absolute path without '..' or whitespace (got '%{cfg.gocache_dir}')",
      }
    else if !(is_valid_abs_dir cfg.cc_cache_socket) then
      'Error {
        message = "mantle-devshell: cc_cache_socket must be a safe non-root absolute path without '..' or whitespace (got '%{cfg.cc_cache_socket}')",
      }
    else if !(is_valid_compile_slot_fairness cfg.compile_slot_fairness) then
      'Error {
        message = "mantle-devshell: compile_slot_fairness must be one of 'fewest-held' or 'round-robin' (got '%{cfg.compile_slot_fairness}')",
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
        "direnv",
        "mantle-bin",
        "nushell",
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
          | doc "Optional explicit per-user Go compile cache directory (must be a private 0700 directory owned by the calling UID; DiskGoCacheBackend fails closed on shared/group-writable directories). Leave empty (default) to use per-UID ${XDG_CACHE_HOME:-$HOME/.cache}/mantle/gocache."
          | String
          | default
          = "",
        cc_cache_socket
          | doc "Daemon-side/devshell.toml metadata path for the compile-cache Unix-domain socket (not exported to client shells)."
          | String
          | default
          = "/run/mantle-rust-cache/daemon.sock",
        rust_cache_async_shared_publish
          | doc "Daemon-only flag recorded in devshell.toml for non-blocking async shared-CAS publication (not exported to client shells)."
          | Bool
          | default
          = true,
        compile_slot_fairness
          | doc "Daemon-only compile-slot scheduling fairness policy recorded in devshell.toml ('fewest-held' or 'round-robin'; not exported to client shells)."
          | String
          | default
          = "fewest-held",
        chunk_affinity_enabled
          | doc "Daemon-only flag recorded in devshell.toml for chunk-affinity remote builder placement (not exported to client shells)."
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
      let has_custom_gocache_dir = cfg.gocache_dir != "" in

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

      let compat_setup_nu = m%"
#!%{p.nushell}/bin/nu
# Managed by OnixOS module onix-core/mantle-devshell. Do not edit manually.
# Idempotent zero-Nix Mantle compat shim installer (refuses to clobber real Nix binaries).

let bin_dir = %{toml_string cfg.compat_shim_dir}
let gc_root_dir = %{toml_string cfg.gc_root_dir}
let mantle_bin = %{toml_string mantle_bin_path}

mkdir $bin_dir $gc_root_dir

# Refuse to clobber any existing real Nix / devenv binaries that are not
# already marked as Mantle compat shims (`# mantle-compat-shim-v1`).
for shim in ["devenv" "nix" "nix-shell"] {
  let target = ($bin_dir | path join $shim)
  let entry = (try { ls -a -D $target | get -o 0 } catch { null })
  if $entry != null {
    let is_mantle_shim = (try {
      open --raw $target
      | into binary
      | bytes at 0..1024
      | decode utf-8
      | lines
      | first 5
      | any { |line| $line | str contains "mantle-compat-shim-v1" }
    } catch { false })
    if not $is_mantle_shim {
      print -e $"mantle-devshell-setup: preserving existing non-Mantle binary at ($target)"
      exit 0
    }
  }
}

^$mantle_bin compat install --bin-dir $bin_dir
"% in

      let rust_cache_env_file =
        std.string.join
          "\n"
          (
            [
              "# Managed by OnixOS module onix-core/mantle-devshell. Do not edit manually.",
              "# Client compile-cache environment (daemon-only toggles live in mantle-rust-cache.service).",
              "RUSTC_WRAPPER=%{cfg.rustc_wrapper_bin}",
              "MANTLE_RUST_CACHE_POLICY=%{cfg.rust_cache_policy_file}",
            ]
            @ (
              if cfg.enable_gocache_prog then
                [
                  "GOCACHEPROG=%{cfg.gocache_prog_bin}",
                ]
                @ (
                  if has_custom_gocache_dir then
                    ["MANTLE_GOCACHE_DIR=%{cfg.gocache_dir}"]
                  else
                    ["# MANTLE_GOCACHE_DIR defaults per-UID to ${XDG_CACHE_HOME:-$HOME/.cache}/mantle/gocache (0700)."]
                )
              else
                []
            )
          )
        ++ "\n"
      in

      let gocache_profile_sh_snippet =
        if cfg.enable_gocache_prog then
          "\n"
          ++ (
            if has_custom_gocache_dir then
              m%"
if [ -z "${GOCACHEPROG+x}" ] \
  && [ -x %{sh_single_quote cfg.gocache_prog_bin} ]; then
  export GOCACHEPROG=%{sh_single_quote cfg.gocache_prog_bin}
  if [ -z "${MANTLE_GOCACHE_DIR+x}" ]; then
    export MANTLE_GOCACHE_DIR=%{sh_single_quote cfg.gocache_dir}
  fi
fi
"%
            else
              m%"
if [ -z "${GOCACHEPROG+x}" ] \
  && [ -x %{sh_single_quote cfg.gocache_prog_bin} ]; then
  export GOCACHEPROG=%{sh_single_quote cfg.gocache_prog_bin}
  if [ -z "${MANTLE_GOCACHE_DIR+x}" ]; then
    if [ -n "${XDG_CACHE_HOME:-}" ]; then
      export MANTLE_GOCACHE_DIR="${XDG_CACHE_HOME}/mantle/gocache"
    elif [ -n "${HOME:-}" ]; then
      export MANTLE_GOCACHE_DIR="${HOME}/.cache/mantle/gocache"
    fi
  fi
fi
"%
          )
        else
          ""
      in

      let rust_cache_profile_sh =
        m%"
# Managed by OnixOS module onix-core/mantle-devshell. Do not edit manually.
# Export live client compile-cache environment (RUSTC_WRAPPER gated on the
# socket_path declared in MANTLE_RUST_CACHE_POLICY).
if [ -z "${MANTLE_RUST_CACHE_POLICY+x}" ]; then
  export MANTLE_RUST_CACHE_POLICY=%{sh_single_quote cfg.rust_cache_policy_file}
fi
_mantle_rust_cache_sock=""
if [ -n "${MANTLE_RUST_CACHE_POLICY}" ] && [ -r "${MANTLE_RUST_CACHE_POLICY}" ]; then
  _mantle_q='"'
  while IFS= read -r _mantle_line || [ -n "${_mantle_line}" ]; do
    case "${_mantle_line}" in
      *"${_mantle_q}socket_path${_mantle_q}"*)
        _mantle_val="${_mantle_line#*"${_mantle_q}socket_path${_mantle_q}"}"
        _mantle_val="${_mantle_val#*:}"
        _mantle_val="${_mantle_val#*"${_mantle_q}"}"
        _mantle_rust_cache_sock="${_mantle_val%%"${_mantle_q}"*}"
        break
        ;;
    esac
  done < "${MANTLE_RUST_CACHE_POLICY}"
  unset _mantle_q _mantle_line _mantle_val
  if [ -z "${_mantle_rust_cache_sock}" ]; then
    _mantle_rust_cache_sock=%{sh_single_quote cfg.rust_cache_socket}
  fi
fi
if [ -x %{sh_single_quote cfg.rustc_wrapper_bin} ] \
  && [ -n "${MANTLE_RUST_CACHE_POLICY}" ] \
  && [ -r "${MANTLE_RUST_CACHE_POLICY}" ] \
  && [ -n "${_mantle_rust_cache_sock}" ] \
  && [ -S "${_mantle_rust_cache_sock}" ]; then
  if [ -z "${RUSTC_WRAPPER+x}" ]; then
    export RUSTC_WRAPPER=%{sh_single_quote cfg.rustc_wrapper_bin}
  fi
fi
unset _mantle_rust_cache_sock
"%
        ++ gocache_profile_sh_snippet
        ++ "\n"
      in

      let gocache_fish_snippet =
        if cfg.enable_gocache_prog then
          "\n"
          ++ (
            if has_custom_gocache_dir then
              m%"
if not set -q GOCACHEPROG; and test -x %{sh_single_quote cfg.gocache_prog_bin}
  set -gx GOCACHEPROG %{sh_single_quote cfg.gocache_prog_bin}
  if not set -q MANTLE_GOCACHE_DIR
    set -gx MANTLE_GOCACHE_DIR %{sh_single_quote cfg.gocache_dir}
  end
end
"%
            else
              m%"
if not set -q GOCACHEPROG; and test -x %{sh_single_quote cfg.gocache_prog_bin}
  set -gx GOCACHEPROG %{sh_single_quote cfg.gocache_prog_bin}
  if not set -q MANTLE_GOCACHE_DIR
    if set -q XDG_CACHE_HOME; and test -n "$XDG_CACHE_HOME"
      set -gx MANTLE_GOCACHE_DIR "$XDG_CACHE_HOME/mantle/gocache"
    else if set -q HOME; and test -n "$HOME"
      set -gx MANTLE_GOCACHE_DIR "$HOME/.cache/mantle/gocache"
    end
  end
end
"%
          )
        else
          ""
      in

      let rust_cache_fish_conf =
        m%"
# Managed by OnixOS module onix-core/mantle-devshell. Do not edit manually.
# Export live client compile-cache environment (RUSTC_WRAPPER gated on the
# socket_path declared in MANTLE_RUST_CACHE_POLICY).
if not set -q MANTLE_RUST_CACHE_POLICY
  set -gx MANTLE_RUST_CACHE_POLICY %{sh_single_quote cfg.rust_cache_policy_file}
end
set -l _mantle_rust_cache_sock ""
if test -n "$MANTLE_RUST_CACHE_POLICY"; and test -r "$MANTLE_RUST_CACHE_POLICY"
  set -l _mantle_matches (string match -r --groups-only -- '"socket_path"\s*:\s*"([^"]+)"' < "$MANTLE_RUST_CACHE_POLICY")
  if test (count $_mantle_matches) -ge 1
    set _mantle_rust_cache_sock $_mantle_matches[1]
  else
    set _mantle_rust_cache_sock %{sh_single_quote cfg.rust_cache_socket}
  end
end
if test -x %{sh_single_quote cfg.rustc_wrapper_bin}; and test -n "$MANTLE_RUST_CACHE_POLICY"; and test -r "$MANTLE_RUST_CACHE_POLICY"; and test -n "$_mantle_rust_cache_sock"; and test -S "$_mantle_rust_cache_sock"
  if not set -q RUSTC_WRAPPER
    set -gx RUSTC_WRAPPER %{sh_single_quote cfg.rustc_wrapper_bin}
  end
end
"%
        ++ gocache_fish_snippet
        ++ "\n"
      in

      let gocache_nu_snippet =
        if cfg.enable_gocache_prog then
          "\n"
          ++ (
            if has_custom_gocache_dir then
              m%"
  let gocache_prog = %{toml_string cfg.gocache_prog_bin}
  let gocache_exec = (try {
    ($gocache_prog | path exists) and ((ls -D -l ($gocache_prog | path expand) | get 0.mode) | str contains "x")
  } catch { false })
  if ("GOCACHEPROG" not-in $env) and $gocache_exec {
    $env.GOCACHEPROG = $gocache_prog
    if ("MANTLE_GOCACHE_DIR" not-in $env) {
      $env.MANTLE_GOCACHE_DIR = %{toml_string cfg.gocache_dir}
    }
  }
"%
            else
              m%"
  let gocache_prog = %{toml_string cfg.gocache_prog_bin}
  let gocache_exec = (try {
    ($gocache_prog | path exists) and ((ls -D -l ($gocache_prog | path expand) | get 0.mode) | str contains "x")
  } catch { false })
  if ("GOCACHEPROG" not-in $env) and $gocache_exec {
    $env.GOCACHEPROG = $gocache_prog
    if ("MANTLE_GOCACHE_DIR" not-in $env) {
      if (($env.XDG_CACHE_HOME? | default "") | is-not-empty) {
        $env.MANTLE_GOCACHE_DIR = ($env.XDG_CACHE_HOME | path join "mantle" "gocache")
      } else if (($env.HOME? | default "") | is-not-empty) {
        $env.MANTLE_GOCACHE_DIR = ($env.HOME | path join ".cache" "mantle" "gocache")
      }
    }
  }
"%
          )
        else
          ""
      in

      let rust_cache_nu =
        m%"
# Managed by OnixOS module onix-core/mantle-devshell. Do not edit manually.
# Source with `use /etc/mantle/rust-cache-env.nu` to export live client compile-cache
# environment (RUSTC_WRAPPER gated on the socket_path declared in MANTLE_RUST_CACHE_POLICY).
export-env {
  if ("MANTLE_RUST_CACHE_POLICY" not-in $env) {
    $env.MANTLE_RUST_CACHE_POLICY = %{toml_string cfg.rust_cache_policy_file}
  }
  let wrapper = %{toml_string cfg.rustc_wrapper_bin}
  let wrapper_exec = (try {
    ($wrapper | path exists) and ((ls -D -l ($wrapper | path expand) | get 0.mode) | str contains "x")
  } catch { false })
  let policy_path = ($env.MANTLE_RUST_CACHE_POLICY? | default "")
  let policy_sock = (try {
    if ($policy_path | is-not-empty) and ($policy_path | path exists) {
      let doc = (open --raw $policy_path | from json)
      let s = ($doc.socket_path? | default "")
      if ($s | is-not-empty) { $s } else { "" }
    } else {
      ""
    }
  } catch { "" })
  let sock_active = (try {
    ($policy_sock | is-not-empty) and (($policy_sock | path type) == "socket")
  } catch { false })
  if $wrapper_exec and $sock_active {
    if ("RUSTC_WRAPPER" not-in $env) {
      $env.RUSTC_WRAPPER = $wrapper
    }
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
            "onixos/mantle-devshell-setup.nu" = {
              mode = "0755",
              text = compat_setup_nu,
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
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/onixos/mantle-devshell-setup.nu",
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
            @ (if cfg.enable_direnv_stdlib then [p.direnv] else [])
            @ (if cfg.enable_compat_shims then [p.nushell] else []),
          environment = env_exports,
          tmpfiles =
            ["d %{cfg.gc_root_dir} 0775 root wheel -"]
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
          compile_slot_fairness = "round-robin",
          chunk_affinity_enabled = false,
        }
      in
      let custom_gocache =
        run {
          gocache_dir = "/home/builder/.cache/mantle/gocache",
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
        gocache_dir = "",
        cc_cache_socket = "/run/mantle-rust-cache/daemon.sock",
        rust_cache_async_shared_publish = true,
        compile_slot_fairness = "fewest-held",
        chunk_affinity_enabled = true,
      }
      in
      let sample_sh = sample.files."profile.d/mantle-rust-cache.sh".text in
      let sample_fish = sample.files."fish/conf.d/mantle-rust-cache.fish".text in
      let sample_nu = sample.files."mantle/rust-cache-env.nu".text in
      let sample_env = sample.files."mantle/rust-cache.env".text in
      let has_no_dead_client_vars = fun txt =>
        !(std.string.contains "MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH" txt)
        && !(std.string.contains "MANTLE_COMPILE_SLOT_FAIRNESS" txt)
        && !(std.string.contains "MANTLE_CHUNK_AFFINITY_ENABLED" txt)
        && !(std.string.contains "MANTLE_CC_CACHE_SOCKET" txt)
        && !(std.string.contains "KILN_MANTLE_RUST_CACHE_SOCKET" txt)
      in
      [
        # Zero-Nix & zero-bash/coreutils package invariant
        !(std.array.any has_nix_pkg interface.packages),
        !(std.array.elem "bash" interface.packages),
        !(std.array.elem "coreutils" interface.packages),
        std.array.elem "nushell" interface.packages,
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
        std.string.contains "gocache_dir = \"\"" sample.files."mantle/devshell.toml".text,
        # Live client env vars only in rust-cache.env and shell/fish/nu snippets
        std.string.contains "RUSTC_WRAPPER=/run/current-system/sw/bin/mantle-rustc-wrapper" sample_env,
        std.string.contains "MANTLE_RUST_CACHE_POLICY=/etc/kiln/mantle-rust-cache-policy.json" sample_env,
        std.string.contains "GOCACHEPROG=/run/current-system/sw/bin/mantle-gocache-prog" sample_env,
        !(std.string.contains "/var/cache/mantle-gocache" sample_env),
        std.string.contains "export RUSTC_WRAPPER='/run/current-system/sw/bin/mantle-rustc-wrapper'" sample_sh,
        std.string.contains "export GOCACHEPROG='/run/current-system/sw/bin/mantle-gocache-prog'" sample_sh,
        std.string.contains "socket_path" sample_sh,
        std.string.contains "XDG_CACHE_HOME" sample_sh,
        !(std.string.contains "/var/cache/mantle-gocache" sample_sh),
        std.string.contains "set -gx RUSTC_WRAPPER '/run/current-system/sw/bin/mantle-rustc-wrapper'" sample_fish,
        std.string.contains "set -gx GOCACHEPROG '/run/current-system/sw/bin/mantle-gocache-prog'" sample_fish,
        std.string.contains "socket_path" sample_fish,
        std.string.contains "XDG_CACHE_HOME" sample_fish,
        !(std.string.contains "/var/cache/mantle-gocache" sample_fish),
        std.string.contains "$env.RUSTC_WRAPPER = $wrapper" sample_nu,
        std.string.contains "$env.GOCACHEPROG = $gocache_prog" sample_nu,
        std.string.contains "socket_path" sample_nu,
        std.string.contains "XDG_CACHE_HOME" sample_nu,
        !(std.string.contains "/var/cache/mantle-gocache" sample_nu),
        !(std.string.contains "save -f" sample_nu),
        !(std.string.contains ".mantle-gocache-probe" sample_nu),
        # Zero dead/daemon-only env vars in client shell snippets & rust-cache.env
        has_no_dead_client_vars sample_sh,
        has_no_dead_client_vars sample_fish,
        has_no_dead_client_vars sample_nu,
        has_no_dead_client_vars sample_env,
        # Zero shared 0775 /var/cache/mantle-gocache tmpfiles rule (DiskGoCacheBackend requires per-UID 0700)
        std.array.elem "d /var/lib/mantle/gcroots/devshells 0775 root wheel -" sample.tmpfiles,
        !(std.array.any (fun rule => std.string.contains "mantle-gocache" rule) sample.tmpfiles),
        # Custom per-user gocache_dir renders without creating any shared 0775 tmpfiles rule
        std.string.contains "export MANTLE_GOCACHE_DIR='/home/builder/.cache/mantle/gocache'" custom_gocache.files."profile.d/mantle-rust-cache.sh".text,
        std.string.contains "set -gx MANTLE_GOCACHE_DIR '/home/builder/.cache/mantle/gocache'" custom_gocache.files."fish/conf.d/mantle-rust-cache.fish".text,
        std.string.contains "$env.MANTLE_GOCACHE_DIR = \"/home/builder/.cache/mantle/gocache\"" custom_gocache.files."mantle/rust-cache-env.nu".text,
        std.string.contains "MANTLE_GOCACHE_DIR=/home/builder/.cache/mantle/gocache" custom_gocache.files."mantle/rust-cache.env".text,
        !(std.array.any (fun rule => std.string.contains "gocache" rule) custom_gocache.tmpfiles),
        std.string.contains ". /etc/profile.d/mantle-rust-cache.sh" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "use_mantle()" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "use_flake()" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "use_devenv()" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "direnv export --format sh" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "shell --print-env sh" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "export MANTLE_SUBSTITUTERS=" sample.files."profile.d/mantle-devshell.sh".text,
        !(std.string.contains "MANTLE_DEVSHELL_CACHE_URLS" sample.files."profile.d/mantle-devshell.sh".text),
        !(std.string.contains "MANTLE_REMOTE_EVAL_HOST" sample.files."profile.d/mantle-devshell.sh".text),
        # Custom polyglot overrides: GOCACHEPROG disabled, round-robin fairness recorded in devshell.toml, zero daemon-only client vars
        !(std.string.contains "GOCACHEPROG" custom_polyglot.files."profile.d/mantle-rust-cache.sh".text),
        !(std.string.contains "GOCACHEPROG" custom_polyglot.files."fish/conf.d/mantle-rust-cache.fish".text),
        !(std.string.contains "GOCACHEPROG" custom_polyglot.files."mantle/rust-cache-env.nu".text),
        !(std.string.contains "GOCACHEPROG" custom_polyglot.files."mantle/rust-cache.env".text),
        !(std.array.any (fun rule => std.string.contains "mantle-gocache" rule) custom_polyglot.tmpfiles),
        has_no_dead_client_vars custom_polyglot.files."profile.d/mantle-rust-cache.sh".text,
        has_no_dead_client_vars custom_polyglot.files."fish/conf.d/mantle-rust-cache.fish".text,
        has_no_dead_client_vars custom_polyglot.files."mantle/rust-cache-env.nu".text,
        std.string.contains "compile_slot_fairness = \"round-robin\"" custom_polyglot.files."mantle/devshell.toml".text,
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
        # Compat shims enabled: pure Nushell setup script + nu --no-config-file ExecStart (no bash script)
        shims_manifest.schema == "onixos.mantle-compat-shims.v1",
        shims_manifest.enabled == true,
        shims_manifest.bin_dir == "/usr/local/bin",
        shims_manifest.shims == ["devenv", "nix", "nix-shell"],
        shims_manifest.no_clobber == true,
        with_shims.packages == [mock_packages."mantle-bin", mock_packages.direnv, mock_packages.nushell],
        std.record.has_field "mantle-devshell-setup.service" with_shims.units,
        std.record.has_field "onixos/mantle-devshell-setup.nu" with_shims.files,
        !(std.record.has_field "onixos/mantle-devshell-setup.sh" with_shims.files),
        with_shims.units."mantle-devshell-setup.service".sections.Service.Type == "oneshot",
        with_shims.units."mantle-devshell-setup.service".sections.Service.RemainAfterExit == "yes",
        with_shims.units."mantle-devshell-setup.service".sections.Service.ExecStart == "%{mock_packages.nushell}/bin/nu --no-config-file /etc/onixos/mantle-devshell-setup.nu",
        with_shims.units."mantle-devshell-setup.service".wanted_by == ["multi-user.target"],
        std.string.contains "#!%{mock_packages.nushell}/bin/nu" with_shims.files."onixos/mantle-devshell-setup.nu".text,
        std.string.contains "compat install --bin-dir $bin_dir" with_shims.files."onixos/mantle-devshell-setup.nu".text,
        !(std.string.contains "--force" with_shims.files."onixos/mantle-devshell-setup.nu".text),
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
        # Validator positive & negative checks (including compile_slot_fairness accepting fewest-held & round-robin and REJECTING fifo)
        onix.testing.assert_ok (_validate_settings_impl base_valid_cfg),
        onix.testing.assert_ok (_validate_settings_impl (base_valid_cfg & { compile_slot_fairness | force = "fewest-held" })),
        onix.testing.assert_ok (_validate_settings_impl (base_valid_cfg & { compile_slot_fairness | force = "round-robin" })),
        onix.testing.assert_ok (_validate_settings_impl (base_valid_cfg & { gocache_dir | force = "/home/builder/.cache/mantle/gocache" })),
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { compile_slot_fairness | force = "fifo" })) "compile_slot_fairness",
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
