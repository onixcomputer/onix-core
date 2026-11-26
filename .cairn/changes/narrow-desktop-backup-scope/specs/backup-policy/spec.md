## ADDED Requirements

### Requirement: The desktop backup leaves out rebuildable bulk

r[onix.backup.desktop_scope] britton-desktop's general Borg job MUST exclude /home/brittonr/models, /home/brittonr/.rustup, /home/brittonr/.elan, /var/lib/radicle-backup and /var/lib/qwen38-p150x2. Other general clients' exclusions MUST remain unchanged. Experiment and build trees MUST be excluded through standard CACHEDIR.TAG markers rather than by name.

#### Scenario: Evaluate the desktop and another client

- GIVEN the desktop-only module and an unchanged shared job
- WHEN britton-desktop's and Aspen3's configurations are evaluated
- THEN the desktop's job excludes the five paths
- AND Aspen3's exclusion list does not contain them

#### Scenario: Back up a tree with excluded and retained data

- GIVEN a model directory, a toolchain directory, a tagged experiment tree and ordinary files
- WHEN Borg creates an archive with the desktop's exclude file and --exclude-caches
- THEN the excluded and tagged contents are absent
- AND the ordinary files restore unchanged

### Requirement: Borg warnings do not disable rename and retention

r[onix.backup.warning_tolerance] General Borg jobs MUST NOT fail a run on a Borg warning (exit status 1 or 100-127), so the archive loses its .failed suffix and prune and compact run. A Borg error (exit status 2 or any other non-warning status) MUST still fail the unit.

#### Scenario: A file changes during the backup

- GIVEN the generated job script
- WHEN borg returns 1 or 100
- THEN the wrapper reports the ignored warning and the script continues

#### Scenario: Borg fails

- GIVEN the generated job script
- WHEN borg returns 2
- THEN the wrapper returns 2 and the unit fails
