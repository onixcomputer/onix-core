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
  let is_valid_url = fun url =>
    std.is_string url
    && std.string.is_match "^(https?|iroh|file|s3)://[^\\s\"'\\\\]+$" url
  in
  let is_valid_remote_host = fun host =>
    std.is_string host
    && (host == "" || std.string.is_match "^[A-Za-z0-9._@:-]+$" host)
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
    else if !(std.array.all is_valid_url cfg.substituters) then
      'Error {
        message = "mantle-devshell: every substituters entry must be a valid http(s)/iroh/file/s3 URL without whitespace or quotes",
      }
    else if !(std.array.all is_valid_url cfg.devshell_cache_urls) then
      'Error {
        message = "mantle-devshell: every devshell_cache_urls entry must be a valid http(s)/iroh/file/s3 URL without whitespace or quotes",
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
  _mantle_eval_fast_or_shell "$mantle_bin" "$@"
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
  if [ -f crunch.ncl ] || [ -f mantle-project.ncl ]; then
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
  if [ -f crunch.ncl ] || [ -f mantle-project.ncl ]; then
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
      in

      {
        output.host = {
          packages =
            [p."mantle-bin"]
            @ (if cfg.enable_direnv_stdlib then [p.direnv] else []),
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
      }
      in
      [
        # Zero-Nix invariant: no nix or nix-store packages declared
        !(std.array.any has_nix_pkg interface.packages),
        # Default configuration: direnv stdlib + profile.d + devshell.toml, no compat shims unit
        sample.packages == [mock_packages."mantle-bin", mock_packages.direnv],
        sample.environment.MANTLE_SUBSTITUTERS == "https://cache.nixos.org",
        sample.environment.MANTLE_DEVSHELL_GC_ROOT_DIR == "/var/lib/mantle/gcroots/devshells",
        !(std.record.has_field "MANTLE_DEVSHELL_CACHE_URLS" sample.environment),
        !(std.record.has_field "MANTLE_REMOTE_EVAL_HOST" sample.environment),
        std.record.has_field "mantle/devshell.toml" sample.files,
        std.record.has_field "direnv/lib/zz-mantle-direnv.sh" sample.files,
        std.record.has_field "profile.d/mantle-devshell.sh" sample.files,
        std.record.has_field "fish/conf.d/mantle-devshell.fish" sample.files,
        !(std.record.has_field "mantle/compat-shims.json" sample.files),
        !(std.record.has_field "mantle-devshell-setup.service" sample.units),
        std.string.contains "substituters = [\"https://cache.nixos.org\"]" sample.files."mantle/devshell.toml".text,
        std.string.contains "devshell_cache_urls = []" sample.files."mantle/devshell.toml".text,
        std.string.contains "remote_eval_host = \"\"" sample.files."mantle/devshell.toml".text,
        std.string.contains "gc_root_dir = \"/var/lib/mantle/gcroots/devshells\"" sample.files."mantle/devshell.toml".text,
        std.string.contains "use_mantle()" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "use_flake()" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "use_devenv()" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "direnv export --format sh" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "shell --print-env sh" sample.files."direnv/lib/zz-mantle-direnv.sh".text,
        std.string.contains "export MANTLE_SUBSTITUTERS=" sample.files."profile.d/mantle-devshell.sh".text,
        !(std.string.contains "MANTLE_DEVSHELL_CACHE_URLS" sample.files."profile.d/mantle-devshell.sh".text),
        !(std.string.contains "MANTLE_REMOTE_EVAL_HOST" sample.files."profile.d/mantle-devshell.sh".text),
        std.array.elem "d /var/lib/mantle/gcroots/devshells 0775 root wheel -" sample.tmpfiles,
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
        # Validator positive & negative checks
        onix.testing.assert_ok (_validate_settings_impl base_valid_cfg),
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { gc_root_dir | force = "relative/path" })) "gc_root_dir",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { gc_root_dir | force = "/var/lib/../etc" })) "gc_root_dir",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { compat_shim_dir | force = "/" })) "compat_shim_dir",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { substituters | force = ["not-a-url"] })) "substituters",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { devshell_cache_urls | force = ["http://bad url"] })) "devshell_cache_urls",
        onix.testing.assert_error_contains (_validate_settings_impl (base_valid_cfg & { remote_eval_host | force = "host; rm -rf /" })) "remote_eval_host",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
