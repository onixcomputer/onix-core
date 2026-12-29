# onix-core home-manager-profiles service (modules/home-manager-profiles).
#
# Each instance applies profile directories <profiles_base_path>/<username>/
# <profile> to one user through Home Manager. Nickel cannot import modules
# or list directories, so this module emits the instance's settings as
# onix.homeManagerProfiles.<instance>; the adapter in the sidecar
# home-manager-profiles.nix turns them into exactly the home-manager
# definitions the Clan module writes.
fun onix =>
  let is_relative_path = fun path =>
    std.is_string path
    && path != ""
    && std.string.substring 0 1 path != "/"
    && !(std.array.elem ".." (std.string.split "/" path))
  in
  let is_profile_name = fun name => std.is_string name && std.string.is_match "^[A-Za-z0-9_][A-Za-z0-9_.-]*$" name in
  let is_package_name = fun name =>
    std.is_string name
    && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._-]*$" name
    && !(std.string.contains ".." name)
    && name != "nix"
    && name != "nix-store"
  in
  ({
    interface = {
      manifest = {
        name = "onix-core/home-manager-profiles",
        description = "Profile-based Home Manager configuration for a user.",
        categories = ["system", "home-manager"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "nixos",
            targets = ["nixos"],
            rationale = "Home Manager's NixOS module, configured through the sidecar adapter",
          },
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "The host producer builds filtered Home Manager profile and activation artifacts; target activation runs without Nix",
          },
        ],
      },
      packages = ["bash", "coreutils", "systemd"],
      host_packages = ["home-manager-activation", "home-manager-profile"],
      roles.default = {
        username
          | doc "User the profiles apply to (home-manager.users.<username>). Required."
          | onix.UnixName
          | optional,
        profiles
          | doc "Profile directories under <profiles_base_path>/<username> to import."
          | Array (std.contract.from_predicate is_profile_name)
          | priority -5
          = [],
        home_state_version
          | doc "home.stateVersion; unset follows system.stateVersion (mkDefault)."
          | onix.NonEmptyString
          | optional,
        profiles_base_path
          | doc "Directory of per-user profile directories, relative to the onix-core flake root. inventory/core/default.nix injects ../home-profiles (inventory/home-profiles) into every Clan instance."
          | std.contract.from_predicate is_relative_path
          | priority -5
          = "inventory/home-profiles",
        extra_system_packages
          | doc "Optional catalog package names (e.g. [\"gawk\"]) merged into /run/current-system/sw/bin on OnixOS hosts alongside Home Manager activation. Defaults to []."
          | Array (std.contract.from_predicate is_package_name)
          | priority -5
          = [],
      },
    },

    impl = fun args =>
      let cfg = args.settings in
      let user_name =
        if std.record.has_field "username" cfg then
          cfg.username
        else
          std.fail_with "home-manager-profiles instance %{args.instance_name}: settings.username is required"
      in
      let extra_host_packages =
        cfg.extra_system_packages
        |> std.array.map (fun name =>
          if std.record.has_field name args.package_paths then
            std.record.get name args.package_paths
          else
            "__onix_package:%{name}"
        )
      in
      {
        output.nixos.onix.homeManagerProfiles."%{args.instance_name}" = {
          username = user_name,
          profiles = cfg.profiles,
          profilesBasePath = cfg.profiles_base_path,
          homeStateVersion = if std.record.has_field "home_state_version" cfg then cfg.home_state_version else null,
        },
        # The host producer builds the same filtered Home Manager package set
        # into both artifacts: activation retains config/unit activation, while
        # profile is installed at the NixOS useUserPackages path before
        # activation. Repeated profile instances for one user deliberately emit
        # identical user-keyed HostOutput fields.
        output.host = {
          packages = extra_host_packages,
          # NixOS normally links this buildEnv at
          # /etc/profiles/per-user/<user>. Install that already-built closure
          # directly; do not claim packages were installed by activation alone.
          files."onixos/home-manager-profile.sh" = {
            mode = "0755",
            text = m%"
              #!%{args.package_paths.bash}/bin/bash
              set -euo pipefail
              profile="$1"
              user="$2"
              profile_root="/etc/profiles/per-user"
              target="$profile_root/$user"
              if [[ ! -d "$profile/bin" ]]; then
                echo "Home Manager executable profile is unavailable: $profile" >&2
                exit 1
              fi
              %{args.package_paths.coreutils}/bin/mkdir -p "$profile_root"
              if [[ -e "$target" && ! -L "$target" ]]; then
                echo "Refusing to replace unmanaged Home Manager profile path: $target" >&2
                exit 1
              fi
              if [[ -L "$target" ]]; then
                current="$(%{args.package_paths.coreutils}/bin/readlink "$target")"
                if [[ "$current" == "$profile" ]]; then
                  exit 0
                fi
                case "$current" in
                  /nix/store/* | /mantle/store/* | /etc/static/* | /home/*/.local/state/home-manager/gcroots/current-home/home-path) ;;
                  *)
                    echo "Refusing to replace non-store Home Manager profile link: $target -> $current" >&2
                    exit 1
                    ;;
                esac
              fi
              temporary="$profile_root/.${user}.onixos-$$"
              trap '"%{args.package_paths.coreutils}/bin/rm" -f "$temporary"' EXIT
              %{args.package_paths.coreutils}/bin/ln -s "$profile" "$temporary"
              %{args.package_paths.coreutils}/bin/mv -Tf "$temporary" "$target"
              trap - EXIT
            "%,
          },
          # The host producer supplies a Nix-command-free activation artifact retaining
          # the complete Home Manager generation payload.
          files."onixos/home-manager-activate.sh" = {
            mode = "0755",
            text = m%"
              #!%{args.package_paths.bash}/bin/bash
              set -euo pipefail
              package="$1"
              state="$HOME/.local/state/onixos/home-manager"
              %{args.package_paths.coreutils}/bin/mkdir -p "$state"
              export newGenPath="$package"
              export hmStatePath="${XDG_STATE_HOME:-$HOME/.local/state}/home-manager"
              export hmDataPath="${XDG_DATA_HOME:-$HOME/.local/share}/home-manager"
              # The producer drops Home Manager's setupVars, which locates the Nix
              # profile and GC roots. This host keeps neither, so those globals are
              # defined and empty; activation still reports them under set -u.
              export genProfilePath="" newGenGcPath="" currentGenGcPath="" legacyGenGcPath=""
              # This OnixOS pointer tracks old managed home-files only; it is
              # not a Nix profile or garbage-collection root. On first cutover
              # from legacy NixOS/greetd-niri, fall back to the legacy Home
              # Manager gcroot so activation upgrades existing symlinks cleanly.
              if old_generation="$(%{args.package_paths.coreutils}/bin/readlink -e "$state/current-generation")"; then
                if [[ -d "$old_generation/home-files" ]]; then
                  export oldGenPath="$old_generation"
                fi
              fi
              if [[ ! -v oldGenPath ]]; then
                if legacy_generation="$(%{args.package_paths.coreutils}/bin/readlink -e "$HOME/.local/state/home-manager/gcroots/current-home")"; then
                  if [[ -d "$legacy_generation/home-files" ]]; then
                    export oldGenPath="$legacy_generation"
                  fi
                fi
              fi
              # Ensure dbus-run-session launched by Home Manager's dconfSettings
              # step can activate ca.desrt.dconf when this system unit runs
              # without an interactive desktop XDG_DATA_DIRS.
              xdg_data_extra="/etc/profiles/per-user/${USER:-$(%{args.package_paths.coreutils}/bin/id -un)}/share:/run/current-system/sw/share"
              if [[ -r "$package/activate" ]]; then
                activate_text="$(<"$package/activate")"
                if [[ "$activate_text" =~ (/(nix|mantle)/store/[^/[:space:]\"]+-dconf-[^/[:space:]\"]+)/bin/dconf ]]; then
                  if [[ -d "${BASH_REMATCH[1]}/share/dbus-1/services" ]]; then
                    xdg_data_extra="${BASH_REMATCH[1]}/share:$xdg_data_extra"
                  fi
                fi
              fi
              export XDG_DATA_DIRS="${xdg_data_extra}${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}"
              "$package/activate" --driver-version 1
              temporary="$state/.current-generation-$$"
              trap '"%{args.package_paths.coreutils}/bin/rm" -f "$temporary"' EXIT
              %{args.package_paths.coreutils}/bin/ln -s "$package" "$temporary"
              %{args.package_paths.coreutils}/bin/mv -Tf "$temporary" "$state/current-generation"
              trap - EXIT
            "%,
          },
          units."home-manager-profile-%{user_name}.service" = {
            sections = {
              Unit = {
                Description = "Install Home Manager package profile for %{user_name}",
                Before = "home-manager-%{user_name}.service",
                RequiresMountsFor = "/nix/store",
              },
              Service = {
                Type = "oneshot",
                User = "root",
                ExecStart = "/etc/onixos/home-manager-profile.sh %{args.package_paths."home-manager-profile"} %{user_name}",
                RemainAfterExit = "yes",
              },
            },
            wanted_by = ["multi-user.target"],
          },
          units."home-manager-%{user_name}.service" = {
            sections = {
              Unit = {
                Description = "Home Manager environment for %{user_name}",
                Before = "systemd-user-sessions.service",
                Requires = "home-manager-profile-%{user_name}.service",
                After = "home-manager-profile-%{user_name}.service",
                RequiresMountsFor = "/home/%{user_name} /home/%{user_name}/.config /home/%{user_name}/.local/state /home/%{user_name}/.cache /home/%{user_name}/.claude /home/%{user_name}/.gemini /home/%{user_name}/.omp /nix/store",
              },
              Service = {
                X-StopIfChanged = "false",
                Type = "oneshot",
                User = user_name,
                Environment = ["HOME=/home/%{user_name}", "HOME_MANAGER_BACKUP_EXT=hm-bak", "QT_QPA_PLATFORM=offscreen"],
                ExecStart = "/etc/onixos/home-manager-activate.sh %{args.package_paths."home-manager-activation"}",
                RemainAfterExit = "yes",
                SyslogIdentifier = "hm-activate-%{user_name}",
                TimeoutStartSec = "5m",
              },
            },
            wanted_by = ["multi-user.target"],
          },
          user_units."systemd-tmpfiles-setup.service" = {
            sections = {
              Unit = {
                Description = "Create User Files and Directories",
                Documentation = "man:tmpfiles.d(5) man:systemd-tmpfiles(8)",
                DefaultDependencies = "no",
                Conflicts = "shutdown.target",
                Before = "basic.target shutdown.target",
                RefuseManualStop = "yes",
              },
              Service = {
                Type = "oneshot",
                RemainAfterExit = "yes",
                ExecStart = "%{args.package_paths.systemd}/bin/systemd-tmpfiles --user --create --remove --boot",
                SuccessExitStatus = "DATAERR",
              },
            },
            wanted_by = ["basic.target"],
          },
          user_units."systemd-tmpfiles-clean.service" = {
            sections = {
              Unit = {
                Description = "Cleanup of User's Temporary Files and Directories",
                Documentation = "man:tmpfiles.d(5) man:systemd-tmpfiles(8)",
                DefaultDependencies = "no",
                Conflicts = "shutdown.target",
                Before = "basic.target shutdown.target",
              },
              Service = {
                Type = "oneshot",
                ExecStart = "%{args.package_paths.systemd}/bin/systemd-tmpfiles --user --clean",
                SuccessExitStatus = "DATAERR",
                IOSchedulingClass = "idle",
                Slice = "background.slice",
              },
            },
          },
          user_units."systemd-tmpfiles-clean.timer" = {
            sections = {
              Unit = {
                Description = "Daily Cleanup of User's Temporary Directories",
                Documentation = "man:tmpfiles.d(5) man:systemd-tmpfiles(8)",
              },
              Timer = { OnStartupSec = "5min", OnUnitActiveSec = "1d" },
            },
            wanted_by = ["timers.target"],
          },
          user_units."capsule@.target" = {
            sections = {
              Unit = {
                Description = "Main Capsule Target for %i",
                Documentation = "man:systemd.special(7)",
                Requires = "basic.target",
                After = "basic.target",
                AllowIsolate = "yes",
              },
            },
          },
          units."capsule.slice" = {
            sections = {
              Unit = {
                Description = "Capsule Slice",
                Documentation = "man:systemd.special(7)",
                Before = "slices.target",
              },
            },
          },
          units."capsule@.service" = {
            sections = {
              Unit = {
                Description = "Capsule Service Manager for %i",
                Documentation = "man:capsule@.service(5)",
                After = "dbus.service systemd-oomd.service",
              },
              Service = {
                User = "c-%i",
                DynamicUser = "yes",
                Type = "notify-reload",
                ExecStart = "%{args.package_paths.systemd}/lib/systemd/systemd --user --unit=capsule@%i.target",
                Environment = ["HOME=/var/lib/capsules/%i", "XDG_RUNTIME_DIR=/run/capsules/%i"],
                StateDirectory = "capsules/%i",
                RuntimeDirectory = "capsules/%i",
                LogExtraFields = "CAPSULE=%i",
                Slice = "capsule.slice",
                ReloadSignal = "RTMIN+25",
                KillMode = "mixed",
                Delegate = ["pids", "memory", "cpu"],
                DelegateSubgroup = "init.scope",
                TasksMax = "infinity",
                TimeoutStopSec = "120s",
                KeyringMode = "inherit",
                OOMScoreAdjust = "100",
                MemoryPressureWatch = "skip",
              },
            },
          },
        },
      },

    tests | not_exported =
      let mock_host_packages = {
        bash = "/nix/store/00000000000000000000000000000000-bash",
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        systemd = "/nix/store/00000000000000000000000000000000-systemd",
        "home-manager-activation" = "/nix/store/00000000000000000000000000000000-home-manager-activation",
        "home-manager-profile" = "/nix/store/00000000000000000000000000000000-home-manager-profile",
      }
      in
      let run_full = fun instance overrides pkgs =>
        impl (
          onix.testing.mock_args {
            service = "home-manager-profiles",
            role_name = 'default,
            settings = interface.roles.default & overrides,
            instance_name = instance,
            machine_name = "aspen2",
            packages = pkgs,
          }
        )
      in
      let run = fun instance overrides =>
        (run_full instance overrides mock_host_packages).output.nixos.onix.homeManagerProfiles."%{instance}"
      in
      let host_out =
        (run_full "hm-aspen3" { username = "brittonr", profiles = ["base", "dev", "noctalia"], extra_system_packages = ["gawk"] } mock_host_packages).output.host
      in
      let host_out_resolved =
        (
          run_full
            "hm-aspen3"
            { username = "brittonr", profiles = ["base", "dev", "noctalia"], extra_system_packages = ["gawk"] }
            (mock_host_packages & { gawk = "/nix/store/00000000000000000000000000000000-gawk" })
        ).output.host
        | onix.host.HostOutput
      in
      let profile_sh = host_out.files."onixos/home-manager-profile.sh".text in
      let activate_sh = host_out.files."onixos/home-manager-activate.sh".text in
      [
        run "hm-server" { username = "brittonr", profiles = ["base", "dev"] } == { username = "brittonr", profiles = ["base", "dev"], profilesBasePath = "inventory/home-profiles", homeStateVersion = null },
        (run "hm-desktop" { username = "brittonr", home_state_version = "26.05" }).homeStateVersion == "26.05",
        (run "hm-empty" { username = "brittonr" }).profiles == [],
        is_relative_path "inventory/home-profiles",
        !(is_relative_path "/nix/store/x-source/inventory/home-profiles"),
        !(is_relative_path "inventory/../secrets"),
        is_profile_name "herdr",
        !(is_profile_name "../base"),
        !(is_profile_name "base/x"),
        is_package_name "gawk",
        !(is_package_name "nix"),
        !(is_package_name "nix-store"),
        !(is_package_name "../gawk"),
        host_out.packages == ["__onix_package:gawk"],
        host_out_resolved.packages == ["/nix/store/00000000000000000000000000000000-gawk"],
        std.string.contains "/mantle/store/*" profile_sh,
        std.string.contains "/home/*/.local/state/home-manager/gcroots/current-home/home-path" profile_sh,
        std.string.contains "$HOME/.local/state/home-manager/gcroots/current-home" activate_sh,
        std.string.contains "if [[ ! -v oldGenPath ]]; then" activate_sh,
        host_out.units."home-manager-brittonr.service".sections.Unit.RequiresMountsFor
          == "/home/brittonr /home/brittonr/.config /home/brittonr/.local/state /home/brittonr/.cache /home/brittonr/.claude /home/brittonr/.gemini /home/brittonr/.omp /nix/store",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
