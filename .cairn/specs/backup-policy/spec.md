# Backup policy Specification

## Purpose

Defines general Borg build-cache exclusions, Aspen3's selected local snapshot policy and the repository-only boundary of the backup optimization.

## Requirements

### Requirement: Reproducible build caches do not enter general Borg archives

r[onix.backup.scope] General Borg clients MUST exclude /home/*/.cargo-target, /home/*/.cargo-target-* and cache contents identified by a valid standard CACHEDIR.TAG. Untagged source/data directories MUST remain eligible even when named target. The dedicated Radicle backup MUST remain unchanged.

#### Scenario: Build output and source share a workspace

- GIVEN canonical and isolated home-level Cargo output, a valid tagged cache, untagged source files, an untagged directory called target and an invalid cache marker
- WHEN the general Borg creation policy runs
- THEN build/cache contents are absent from the archive
- AND retained source/data bytes can be restored unchanged

### Requirement: Aspen3 uses the selected lean local snapshot policy

r[onix.backup.aspen3_snapshots] Aspen3 MUST disable the 15-minute snapshot timer and retain 8 hourly, 7 daily, 4 weekly and 1 monthly local snapshots through the standard NixOS ZFS policy. Dataset opt-in and other machines' snapshot policy MUST remain unchanged.

#### Scenario: Generate Aspen3's snapshot units

- GIVEN the selected lean local policy
- WHEN the NixOS configuration is evaluated
- THEN no frequent snapshot timer is generated
- AND the hourly service retains 8 snapshots while daily, weekly and monthly retention remains 7, 4 and 1

### Requirement: Repository optimization does not mutate recovery data

r[onix.backup.boundary] This change MUST preserve general Borg schedules and retention, Radicle backup policy and RustFS/database recovery policy. Verification MUST use isolated data and configuration evaluation, without production backup runs, deployment, backup pruning, dataset migration or Aspen3 SSD access/recovery. Documentation MUST distinguish verified repository configuration from live protection and storage savings.

#### Scenario: Complete the repository-only change

- GIVEN the desktop's pre-existing Borg failure and unavailable Aspen1
- WHEN implementation and verification finish
- THEN no repair, successful live backup, deployment or reclaimed storage is claimed
- AND existing backup data and the external SSD recovery hold remain untouched
