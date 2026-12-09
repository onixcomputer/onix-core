{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  gib = 1024 * 1024 * 1024;
  pool = "zroot";
  userName = "brittonr";
  userHome = "/home/brittonr";
  zfsPackage = config.boot.zfs.package;

  # Britton's sizes for the 952 GiB pool. Reservations come out of free space,
  # so shrink-first rebalancing runs hourly alongside pressure-aware cleanup.
  agentsReservationGib = 40;
  agentsHeadroomGib = 15;
  nixHeadroomGib = 20;
  rootHeadroomGib = 15;
  emergencyReserveGib = 10;
  cacheQuotaGib = 120;
  cargoTargetQuotaGib = 64;
  worktreesQuotaGib = 64;
  kacheNixQuotaGib = 32;
  varTmpQuotaGib = 40;
  homeRefquotaGib = 650;

  poolPressurePercent = 85;
  poolCriticalFreeGib = 40;
  poolEmergencyFreeGib = 20;
  staleTargetDays = 7;
  pressureStaleTargetDays = 2;
  staleWorktreeTargetDays = 3;
  pressureStaleWorktreeTargetDays = 1;
  staleRootDays = 14;
  keepSystemGenerations = 15;
  codexStagingMinutes = 24 * 60;

  migrateUnit = "aspen3-storage-migrate";
  migrateNestedUnit = "aspen3-storage-migrate-nested";
  markerDir = "/var/lib/aspen3-storage/migrated";
  agentsDataset = "${pool}/agents";
  reserveDataset = "${pool}/reserved";

  # r[impl onix.aspen3.storage.disposable]
  # r[impl onix.aspen3.storage.agents]
  # Directories that leave zroot/home or zroot/root for their own datasets.
  # Build output, worktrees, kache-nix, and /var/tmp are capped and never
  # snapshotted; AI tooling state (omp, Claude, Gemini/agy, and herdr/rex
  # config and state) shares zroot/agents with dynamic headroom so agent
  # transcripts and session state never hit ENOSPC when other datasets fill.
  topMovedDirectories = [
    {
      name = "cargo-target";
      dataset = "${pool}/cargo-target";
      path = "${userHome}/.cargo-target";
      quotaGib = cargoTargetQuotaGib;
      snapshots = false;
    }
    {
      name = "cache";
      dataset = "${pool}/cache";
      path = "${userHome}/.cache";
      quotaGib = cacheQuotaGib;
      snapshots = false;
    }
    {
      name = "kache-nix";
      dataset = "${pool}/kache-nix";
      path = "/var/cache/kache-nix";
      quotaGib = kacheNixQuotaGib;
      snapshots = false;
    }
    {
      name = "var-tmp";
      dataset = "${pool}/var-tmp";
      path = "/var/tmp";
      quotaGib = varTmpQuotaGib;
      snapshots = false;
    }
    {
      name = "omp";
      dataset = "${agentsDataset}/omp";
      path = "${userHome}/.omp";
    }
    {
      name = "claude";
      dataset = "${agentsDataset}/claude";
      path = "${userHome}/.claude";
    }
    {
      name = "gemini";
      dataset = "${agentsDataset}/gemini";
      path = "${userHome}/.gemini";
    }
    {
      name = "config";
      dataset = "${agentsDataset}/config";
      path = "${userHome}/.config";
    }
    {
      name = "state";
      dataset = "${agentsDataset}/state";
      path = "${userHome}/.local/state";
    }
  ];

  # Nested datasets whose mount point sits inside another moved dataset.
  # Ephemeral git worktrees live under ~/.local/state/worktrees, so giving them
  # their own capped, unsnapshotted dataset keeps them from eating zroot/agents
  # headroom or bloating snapshots.
  nestedMovedDirectories = [
    {
      name = "worktrees";
      dataset = "${pool}/worktrees";
      path = "${userHome}/.local/state/worktrees";
      parentPath = "${userHome}/.local/state";
      quotaGib = worktreesQuotaGib;
      snapshots = false;
    }
  ];

  movedDirectories = topMovedDirectories ++ nestedMovedDirectories;

  gibString = n: "${toString n}G";
  gibBytes = n: toString (n * gib);
  datasetName = dataset: lib.removePrefix "${pool}/" dataset;
  snapshotFlag = enabled: if enabled then "true" else "false";

  # r[impl onix.aspen3.storage.migration]
  migrator = pkgs.writeShellApplication {
    name = migrateUnit;
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
      pkgs.gawk
      pkgs.gnugrep
      pkgs.systemd
      pkgs.util-linux
      zfsPackage
    ];
    text = ''
      marker_dir=${lib.escapeShellArg markerDir}
      stage_root=/run/${migrateUnit}
      agents_dataset=${lib.escapeShellArg agentsDataset}
      agents_reservation=${gibBytes agentsReservationGib}
      declare -A dataset_of path_of parent_of
      ${lib.concatMapStrings (directory: ''
        dataset_of[${directory.name}]=${lib.escapeShellArg directory.dataset}
        path_of[${directory.name}]=${lib.escapeShellArg directory.path}
        parent_of[${directory.name}]=${lib.escapeShellArg (directory.parentPath or "")}
      '') movedDirectories}
      top_names=(${
        lib.concatMapStringsSep " " (directory: lib.escapeShellArg directory.name) topMovedDirectories
      })
      nested_names=(${
        lib.concatMapStringsSep " " (directory: lib.escapeShellArg directory.name) nestedMovedDirectories
      })

      log() { echo "${migrateUnit}: $*"; }

      # PIDs with a file, working directory, root or mapping under $1.
      holders() {
        local dir=$1 proc link
        for proc in /proc/[0-9]*; do
          for link in "$proc"/cwd "$proc"/root "$proc"/fd/*; do
            link=$(readlink "$link" 2>/dev/null) || continue
            case $link in
              "$dir" | "$dir"/*)
                printf '%s ' "''${proc#/proc/}"
                continue 2
                ;;
            esac
          done
          if grep -qsF -- " $dir/" "$proc/maps"; then
            printf '%s ' "''${proc#/proc/}"
          fi
        done
      }

      # "<entries> <regular-file bytes>" of a tree on one file system. A file
      # that vanishes mid-scan changes the count, which fails the comparison.
      summary() {
        { find "$1" -xdev -printf '%y %s\n' 2>/dev/null || true; } |
          awk '{ n++; if ($1 == "f") b += $2 } END { printf "%d %d\n", n, b }'
      }

      # Copy one directory onto its dataset, check the copy, then record the
      # marker and keep the original beside it as <path>.pre-zfs. Every step
      # is checked explicitly: a live run calls this from an `if`, where
      # errexit does not apply. A failure before the marker leaves the
      # original in place and its mount skipped.
      migrate() (
        name=$1
        dataset=''${dataset_of[$name]}
        path=''${path_of[$name]}
        parent=''${parent_of[$name]}
        marker=$marker_dir/$name
        stage=$stage_root/$name
        started=$SECONDS

        [ -e "$marker" ] && exit 0
        if [ -n "$parent" ] && ! mountpoint -q "$parent"; then
          log "$name: parent $parent is not mounted yet; skipping"
          exit 0
        fi
        if ! zfs list -H -o name "$dataset" >/dev/null 2>&1; then
          log "$name: $dataset does not exist; $path stays on /home"
          exit 1
        fi
        if mountpoint -q "$path"; then
          log "$name: $path is already a mount point; nothing moved"
          exit 1
        fi
        if [ -e "$path.pre-zfs" ]; then
          log "$name: $path.pre-zfs exists; move it away before migrating"
          exit 1
        fi
        busy=$(holders "$path")
        if [ -n "$busy" ]; then
          log "$name: $path is in use by PIDs $busy; nothing moved"
          exit 1
        fi

        if [ -d "$path" ]; then
          owner=$(stat -c %u:%g "$path")
          mode=$(stat -c %a "$path")
        else
          owner=$(stat -c %u:%g "$(dirname "$path")")
          mode=700
        fi

        if ! mkdir -p "$stage"; then
          log "$name: could not create $stage"
          exit 1
        fi
        trap 'if mountpoint -q "$stage"; then umount "$stage"; fi' EXIT
        if ! mount -t zfs "$dataset" "$stage" ||
          [ "$(findmnt -n -o SOURCE --mountpoint "$stage")" != "$dataset" ]; then
          log "$name: could not mount $dataset at $stage"
          exit 1
        fi
        # Without a marker, anything on the dataset is left from an
        # interrupted attempt.
        if ! find "$stage" -mindepth 1 -maxdepth 1 -exec rm -rf --one-file-system -- {} +; then
          log "$name: could not empty $dataset"
          exit 1
        fi

        want="0 0"
        if [ -d "$path" ]; then
          if ! cp -a -x --reflink=auto -- "$path/." "$stage/"; then
            log "$name: copying $path failed; it stays on /home"
            exit 1
          fi
          want=$(summary "$path")
          got=$(summary "$stage")
          busy=$(holders "$path")
          if [ "$want" != "$got" ] || [ -n "$busy" ]; then
            log "$name: copy check failed (source $want, copy $got, in use by ''${busy:-nothing}); $path stays on /home"
            exit 1
          fi
        fi
        if ! chown "$owner" "$stage" || ! chmod "$mode" "$stage" || ! umount "$stage"; then
          log "$name: could not finish $dataset; $path stays on /home"
          exit 1
        fi

        # The marker comes first: if the boot stops after it, the verified
        # copy mounts over the original instead of the original disappearing.
        if ! mkdir -p "$marker_dir" ||
          ! printf '%s %s %s\n' "$(date -u +%FT%TZ)" "$dataset" "$want" >"$marker"; then
          log "$name: could not write $marker; $path stays on /home"
          exit 1
        fi
        kept="no original existed"
        if [ -d "$path" ]; then
          if mv -T -- "$path" "$path.pre-zfs"; then
            kept="the original is $path.pre-zfs"
          else
            kept="could not rename $path, so the dataset mounts over it"
          fi
        fi
        if ! install -d -o "''${owner%:*}" -g "''${owner#*:}" -m "$mode" -- "$path"; then
          log "$name: could not create the mount point $path"
          exit 1
        fi
        log "$name: moved $path (entries and bytes: $want) to $dataset in $((SECONDS - started))s; $kept"
      )

      if [ "$(findmnt -n -o SOURCE --mountpoint /home || true)" != ${lib.escapeShellArg "${pool}/home"} ]; then
        log "/home is not mounted from ${pool}/home; nothing moves"
        exit 0
      fi

      status=0
      if [ "$#" -eq 0 ] || [ "''${1:-}" = "--nested" ]; then
        state=$(systemctl is-system-running 2>/dev/null || true)
        case $state in
          initializing | starting) ;;
          *)
            log "the system is $state; directories move only during boot, before anything uses them"
            exit 0
            ;;
        esac
        if [ "''${1:-}" = "--nested" ]; then
          batch=("''${nested_names[@]}")
        else
          batch=("''${top_names[@]}")
        fi
        pids=()
        for name in "''${batch[@]}"; do
          migrate "$name" &
          pids+=("$!")
        done
        for pid in "''${pids[@]}"; do
          wait "$pid" || status=1
        done
      else
        # Live run for named directories nothing holds open.
        for name in "$@"; do
          if [ -z "''${path_of[$name]+set}" ]; then
            log "unknown directory $name"
            status=1
          elif migrate "$name"; then
            systemctl start "$(systemd-escape --path --suffix=mount "''${path_of[$name]}")" || status=1
          else
            status=1
          fi
        done
      fi

      if [ -e "$marker_dir/omp" ]; then
        used=$(zfs get -Hp -o value usedbydataset,usedbysnapshots,usedbychildren "$agents_dataset" | awk '{ s += $1 } END { printf "%d", s }')
        gib=${toString gib}
        want=$(((used + ${gibBytes agentsHeadroomGib} + gib - 1) / gib * gib))
        if [ "$want" -lt "$agents_reservation" ]; then
          want=$agents_reservation
        fi
        if [ "$(zfs get -Hp -o value reservation "$agents_dataset")" != "$want" ]; then
          zfs set reservation="$want" "$agents_dataset" ||
            log "could not reserve $want bytes for $agents_dataset"
        fi
      fi
      exit "$status"
    '';
  };

  # r[impl onix.aspen3.storage.properties]
  # ZFS keeps dataset properties across reinstalls of the configuration, and
  # disko only applies them when it creates a pool. Activation therefore
  # creates missing datasets and re-applies the properties on every switch.
  zfsProperties = pkgs.writeShellApplication {
    name = "aspen3-storage-zfs-properties";
    runtimeInputs = [
      pkgs.gawk
      zfsPackage
    ];
    text = ''
      gib=${toString gib}
      warn() { echo "aspen3-storage: $*" >&2; }
      exists() { zfs list -H -o name "$1" >/dev/null 2>&1; }

      create() {
        local dataset=$1
        shift
        exists "$dataset" || zfs create "$@" "$dataset" || warn "could not create $dataset"
      }

      # set_property DATASET PROPERTY VALUE (bytes for sizes)
      set_property() {
        exists "$1" || return 0
        [ "$(zfs get -Hp -o value "$2" "$1")" = "$3" ] && return 0
        zfs set "$2=$3" "$1" || warn "could not set $2=$3 on $1"
      }

      # Compute HEADROOM bytes above what DATASET uses now, rounded up to GiB,
      # floored at MIN_BYTES.
      desired_headroom() {
        local used want min_bytes
        min_bytes=''${3:-0}
        used=$(zfs get -Hp -o value usedbydataset,usedbysnapshots,usedbychildren "$1" | awk '{ s += $1 } END { printf "%d", s }')
        want=$(((used + $2 + gib - 1) / gib * gib))
        if [ "$want" -lt "$min_bytes" ]; then
          want=$min_bytes
        fi
        printf '%s\n' "$want"
      }

      # Shrink-only pass first so headroom released by GC or cleanup flows back
      # to the pool before any dataset tries to raise its reservation.
      shrink_headroom() {
        local current want
        exists "$1" || return 0
        current=$(zfs get -Hp -o value reservation "$1")
        want=$(desired_headroom "$1" "$2" "''${3:-0}")
        if [ "$current" -gt "$want" ]; then
          set_property "$1" reservation "$want"
        fi
      }

      reserve_headroom() {
        local want
        exists "$1" || return 0
        want=$(desired_headroom "$1" "$2" "''${3:-0}")
        set_property "$1" reservation "$want"
      }

      create ${agentsDataset} -o mountpoint=none -o canmount=off -o com.sun:auto-snapshot=true
      ${lib.concatMapStrings (directory: ''
        create ${directory.dataset} -o mountpoint=legacy${
          lib.optionalString (
            directory ? snapshots
          ) " -o com.sun:auto-snapshot=${snapshotFlag directory.snapshots}"
        }${lib.optionalString (directory ? quotaGib) " -o quota=${gibString directory.quotaGib}"}
      '') movedDirectories}
      create ${reserveDataset} -o mountpoint=none -o canmount=off

      ${lib.concatMapStrings (directory: ''
        ${lib.optionalString (
          directory ? quotaGib
        ) "set_property ${directory.dataset} quota ${gibBytes directory.quotaGib}"}
        ${lib.optionalString (
          directory ? snapshots
        ) "set_property ${directory.dataset} com.sun:auto-snapshot ${snapshotFlag directory.snapshots}"}
      '') movedDirectories}
      set_property ${agentsDataset} com.sun:auto-snapshot true
      set_property ${reserveDataset} refreservation ${gibBytes emergencyReserveGib}
      set_property ${pool}/home refquota ${gibBytes homeRefquotaGib}

      # Pass 1: release excess headroom from shrunk datasets first.
      shrink_headroom ${pool}/root ${gibBytes rootHeadroomGib}
      shrink_headroom ${pool}/nix ${gibBytes nixHeadroomGib}
      if [ -e ${markerDir}/omp ]; then
        shrink_headroom ${agentsDataset} ${gibBytes agentsHeadroomGib} ${gibBytes agentsReservationGib}
      fi

      # Pass 2: enforce target headroom, prioritizing zroot/agents so agy, omp,
      # Claude, and rex always keep exclusive write headroom.
      if [ -e ${markerDir}/omp ]; then
        reserve_headroom ${agentsDataset} ${gibBytes agentsHeadroomGib} ${gibBytes agentsReservationGib}
      fi
      reserve_headroom ${pool}/root ${gibBytes rootHeadroomGib}
      reserve_headroom ${pool}/nix ${gibBytes nixHeadroomGib}
    '';
  };

  # Hourly rebalance + low-disk circuit breaker so reservations shrink back
  # after GC/cleanup and pool pressure triggers automated reclamation before
  # zroot/home or zroot/agents can ever reach 0B free.
  diskPressureGuard = pkgs.writeShellApplication {
    name = "aspen3-disk-pressure-guard";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      nix
      systemd
      zfsPackage
    ];
    text = ''
      ${lib.getExe zfsProperties} || true

      gib=${toString gib}
      read -r free_bytes capacity_raw < <(zpool list -Hp -o free,capacity ${pool} 2>/dev/null || printf '0 0\n')
      capacity=''${capacity_raw%\%}
      free_gib=$((free_bytes / gib))

      if [ "$free_gib" -lt ${toString poolCriticalFreeGib} ] || [ "$capacity" -ge ${toString poolPressurePercent} ]; then
        echo "aspen3-disk-pressure-guard: pool ${pool} under pressure (''${free_gib} GiB free, ''${capacity}% capacity)" >&2

        # Purge stale local kache-nix entries when no managed daemon is running.
        kache_dir=/var/cache/kache-nix/user-${userName}
        if [ -d "$kache_dir/store" ] && [ ! -S "$kache_dir/daemon.sock" ]; then
          find "$kache_dir/store" -mindepth 1 -maxdepth 1 ! -name staging -mtime +0 \
            -exec rm -rf --one-file-system -- {} + 2>/dev/null || true
          rm -rf --one-file-system -- "$kache_dir/upload-queue" 2>/dev/null || true
        fi

        systemctl start --no-block cargo-target-prune.service kiln-disk-gc.service || true

        if [ "$free_gib" -lt ${toString poolEmergencyFreeGib} ]; then
          echo "aspen3-disk-pressure-guard: EMERGENCY free space (''${free_gib} GiB < ${toString poolEmergencyFreeGib} GiB); pruning old NixOS generations and triggering fast-nix-gc" >&2
          nix-env --profile /nix/var/nix/profiles/system --delete-generations +10 || true
          systemctl start --no-block fast-nix-gc.service || true
        fi

        ${lib.getExe zfsProperties} || true
      fi
    '';
  };

  # r[impl onix.aspen3.storage.cargo_cleanup]
  # Pressure-aware Cargo build output cleanup (CACHEDIR.TAG, Git-ignored for
  # canonical repos, idle window tightened when zroot >= 85% capacity), plus
  # ad-hoc Cargo target dirs under ~/.cache/* and idle shared target profiles.
  cargoTargetPruner = pkgs.writeShellApplication {
    name = "prune-stale-cargo-targets";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      git
      gnugrep
      procps
      util-linux
      zfsPackage
    ];
    text = ''
      git_root=${lib.escapeShellArg "${userHome}/git"}
      user_home=${lib.escapeShellArg userHome}
      shared_target=${lib.escapeShellArg "${userHome}/.cargo-target"}
      stale_days=${toString staleTargetDays}
      stale_worktree_days=${toString staleWorktreeTargetDays}
      lock_file="$user_home/.local/state/cargo-target-prune.lock"

      capacity="$(zpool list -H -o capacity ${pool} 2>/dev/null | tr -d '%' || true)"
      if [ -n "$capacity" ] && [ "$capacity" -ge ${toString poolPressurePercent} ]; then
        echo "cargo-target-prune: ${pool} at ''${capacity}% capacity, using pressure windows"
        stale_days=${toString pressureStaleTargetDays}
        stale_worktree_days=${toString pressureStaleWorktreeTargetDays}
      fi

      mkdir -p "$(dirname "$lock_file")"
      exec 9>"$lock_file"
      if ! flock -n 9; then
        echo "cargo-target-prune: another prune is active"
        exit 0
      fi

      # Rely on per-directory mtime checks (idle) rather than skipping the whole
      # pass when an unrelated Cargo build is active on this multi-agent host.
      idle() { [ -z "$(find "$1" -xdev -type f -mtime -"$2" -print -quit)" ]; }
      remove() {
        echo "cargo-target-prune: removing stale build output $1"
        rm -rf --one-file-system -- "$1"
      }

      while IFS= read -r -d "" target_dir; do
        [ -f "$target_dir/CACHEDIR.TAG" ] || continue
        git -C "$(dirname "$target_dir")" check-ignore -q "$target_dir" || continue
        if idle "$target_dir" "$stale_days"; then remove "$target_dir"; fi
      done < <(find "$git_root" -xdev -type d \( -name target -o -name .cargo-target \) -prune -print0)

      for target_dir in "$user_home"/.cargo-target-*; do
        [ -f "$target_dir/CACHEDIR.TAG" ] || continue
        if idle "$target_dir" "$stale_days"; then remove "$target_dir"; fi
      done

      for worktree_root in \
        "$user_home/.gemini/antigravity-cli/worktrees" \
        "$user_home/.herdr/worktrees" \
        "$user_home/.local/state/worktrees"; do
        if [ -d "$worktree_root" ]; then
          while IFS= read -r -d "" target_dir; do
            [ -f "$target_dir/CACHEDIR.TAG" ] || continue
            if idle "$target_dir" "$stale_worktree_days"; then
              remove "$target_dir"
            fi
          done < <(find "$worktree_root" -xdev -type d \( -name target -o -name .cargo-target \) -prune -print0)
        fi
      done

      # Prune ad-hoc CARGO_TARGET_DIR directories created inside ~/.cache/*
      # (only those tagged by Cargo itself, never fontconfig/uv/nix/etc.).
      if [ -d "$user_home/.cache" ]; then
        while IFS= read -r -d "" tag_file; do
          grep -qi "created by cargo" "$tag_file" || continue
          target_dir="$(dirname "$tag_file")"
          [ "$target_dir" != "$user_home/.cache" ] || continue
          if idle "$target_dir" "$stale_worktree_days"; then
            remove "$target_dir"
          fi
        done < <(find "$user_home/.cache" -xdev -maxdepth 3 -type f -name CACHEDIR.TAG -print0)
      fi

      if [ -f "$shared_target/CACHEDIR.TAG" ]; then
        for profile_dir in "$shared_target"/*/; do
          profile_dir=''${profile_dir%/}
          [ -d "$profile_dir" ] || continue
          if idle "$profile_dir" "$stale_days"; then remove "$profile_dir"; fi
        done
      fi
    '';
  };

  # r[impl onix.aspen3.storage.garbage]
  storageCleanup = pkgs.writeShellApplication {
    name = "aspen3-storage-cleanup";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      nix
    ];
    text = ''
      codex_staging=${lib.escapeShellArg "${userHome}/.codex/.tmp/bundled-marketplaces"}
      stale_root_days=${toString staleRootDays}

      # Keep system profile generation count bounded even during rapid deploy
      # waves so fast-nix-gc can reclaim old closures.
      nix-env --profile /nix/var/nix/profiles/system --delete-generations +${toString keepSystemGenerations} || true

      # Codex leaves a read-only staging copy of its bundled plugins at every
      # start; only root can remove them.
      if [ -d "$codex_staging" ]; then
        find "$codex_staging" -mindepth 1 -maxdepth 1 -type d -name 'openai-bundled.staging-*' \
          -mmin +${toString codexStagingMinutes} -print0 |
          while IFS= read -r -d "" staging; do
            echo "storage-cleanup: removing Codex staging copy $staging"
            rm -rf --one-file-system -- "$staging"
          done
      fi

      # Build-result links in scratch locations keep their closures alive
      # until someone deletes them.
      for auto_root in /nix/var/nix/gcroots/auto/*; do
        root=$(readlink "$auto_root") || continue
        case $root in
          /tmp/* | /var/tmp/* | /dev/shm/* | ${lib.escapeShellArg userHome}/.cache/* | ${lib.escapeShellArg userHome}/scratch/*) ;;
          *) continue ;;
        esac
        [ -L "$root" ] || continue
        case $(readlink "$root") in
          /nix/store/*) ;;
          *) continue ;;
        esac
        if [ -n "$(find "$root" -maxdepth 0 -mtime +"$stale_root_days" -print)" ]; then
          echo "storage-cleanup: removing GC root $root"
          rm -f -- "$root"
        fi
      done
    '';
  };

  lowPriority = {
    Nice = 19;
    IOSchedulingClass = "idle";
  };
in
{
  disko.devices.zpool.${pool}.datasets = {
    agents = {
      type = "zfs_fs";
      options = {
        mountpoint = "none";
        canmount = "off";
        reservation = gibString agentsReservationGib;
        "com.sun:auto-snapshot" = "true";
      };
    };
    reserved = {
      type = "zfs_fs";
      options = {
        mountpoint = "none";
        canmount = "off";
        refreservation = gibString emergencyReserveGib;
      };
    };
  }
  // lib.listToAttrs (
    map (
      directory:
      lib.nameValuePair (datasetName directory.dataset) {
        type = "zfs_fs";
        mountpoint = directory.path;
        options = {
          mountpoint = "legacy";
        }
        // lib.optionalAttrs (directory ? quotaGib) { quota = gibString directory.quotaGib; }
        // lib.optionalAttrs (directory ? snapshots) {
          "com.sun:auto-snapshot" = snapshotFlag directory.snapshots;
        };
        # Ordered before local-fs.target like a required mount, but a
        # missing dataset must not stop the boot. Nested datasets wait for
        # their parent mount and the nested migrator pass.
        mountOptions = [
          "defaults"
          "nofail"
          "x-systemd.before=local-fs.target"
          "x-systemd.after=${if directory ? parentPath then migrateNestedUnit else migrateUnit}.service"
        ]
        ++ lib.optionals (directory ? parentPath) [
          "x-systemd.requires-mounts-for=${directory.parentPath}"
        ];
      }
    ) movedDirectories
  );

  services.journald.settings.Journal = {
    SystemMaxUse = "500M";
    RuntimeMaxUse = "256M";
    MaxRetentionSec = "14day";
  };

  services.fast-nix-gc = {
    # Override the shared boot-partition-gc tag's mkForce "14d" on aspen3's
    # 952 GiB NVMe so rapid deploy waves stay bounded.
    deleteOlderThan = lib.mkOverride 40 "5d";
    ensureFree = lib.mkOverride 40 "40G";
  };

  environment.systemPackages = [
    migrator
    diskPressureGuard
  ];

  # r[impl onix.aspen3.storage.reservations]
  system.activationScripts.aspen3-storage-zfs = ''
    ${lib.getExe zfsProperties} || echo "aspen3-storage: ZFS properties were not applied" >&2
  '';

  systemd = {
    coredump.settings.Coredump = {
      MaxUse = "1G";
      ExternalSizeMax = "1G";
    };

    # Age out scratch directories in /tmp and /var/tmp so one-off build or
    # proof trees cannot accumulate indefinitely.
    tmpfiles.settings."tmp" = {
      "/tmp".q = {
        mode = "1777";
        user = "root";
        group = "root";
        age = "2d";
      };
      "/var/tmp".q = {
        mode = "1777";
        user = "root";
        group = "root";
        age = "7d";
      };
    };

    # A directory mounts only after its contents are on the dataset, so a
    # switch never hides a live directory under an empty mount.
    units = lib.listToAttrs (
      map (
        directory:
        lib.nameValuePair "${utils.escapeSystemdPath directory.path}.mount" {
          overrideStrategy = "asDropin";
          text = ''
            [Unit]
            ConditionPathExists=${markerDir}/${directory.name}
          '';
        }
      ) movedDirectories
    );

    services = {
      ${migrateUnit} = {
        description = "Move aspen3 directories onto their ZFS datasets before anything uses them";
        wantedBy = [ "local-fs.target" ];
        after = [ "zfs-import.target" ];
        before = [
          "local-fs.target"
          "shutdown.target"
        ];
        conflicts = [ "shutdown.target" ];
        unitConfig = {
          DefaultDependencies = false;
          RequiresMountsFor = [
            userHome
            markerDir
          ];
        };
        restartIfChanged = false;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = lib.getExe migrator;
          TimeoutStartSec = "45min";
        };
      };

      ${migrateNestedUnit} = {
        description = "Move nested aspen3 directories (e.g. worktrees) onto their ZFS datasets";
        wantedBy = [ "local-fs.target" ];
        after = [
          "${migrateUnit}.service"
          "${utils.escapeSystemdPath "${userHome}/.local/state"}.mount"
        ];
        before = [
          "local-fs.target"
          "shutdown.target"
        ];
        conflicts = [ "shutdown.target" ];
        unitConfig = {
          DefaultDependencies = false;
          RequiresMountsFor = [
            "${userHome}/.local/state"
            markerDir
          ];
        };
        restartIfChanged = false;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${lib.getExe migrator} --nested";
          TimeoutStartSec = "45min";
        };
      };

      aspen3-disk-pressure-guard = {
        description = "Rebalance aspen3 ZFS headroom reservations and guard against low disk space";
        serviceConfig = lowPriority // {
          Type = "oneshot";
          ExecStart = lib.getExe diskPressureGuard;
        };
      };

      cargo-target-prune = {
        description = "Remove inactive Cargo target directories";
        unitConfig.ConditionPathIsDirectory = "${userHome}/git";
        serviceConfig = lowPriority // {
          Type = "oneshot";
          User = userName;
          ExecStart = lib.getExe cargoTargetPruner;
        };
      };

      aspen3-storage-cleanup = {
        description = "Prune old NixOS generations, Codex staging copies, and scratch GC roots";
        serviceConfig = lowPriority // {
          Type = "oneshot";
          ExecStart = lib.getExe storageCleanup;
        };
      };
    };

    timers = {
      aspen3-disk-pressure-guard = {
        description = "Hourly ZFS reservation rebalance and disk pressure guard";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "hourly";
          Persistent = true;
          RandomizedDelaySec = "5m";
        };
      };

      cargo-target-prune = {
        description = "Six-hourly pressure-aware stale Cargo target cleanup";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "00/6:00";
          Persistent = true;
          RandomizedDelaySec = "30m";
        };
      };

      aspen3-storage-cleanup = {
        description = "Daily NixOS generation, Codex staging, and scratch GC root cleanup";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "daily";
          Persistent = true;
          RandomizedDelaySec = "1h";
        };
      };
    };
  };
}
