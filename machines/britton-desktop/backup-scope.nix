# r[impl onix.backup.desktop_scope]
# Desktop-only exclusions for the general Borg job. Model weights and the
# Qwen service state can be downloaded or regenerated, toolchains reinstall,
# and /var/lib/radicle-backup holds aspen1's own Borg repository, so copying
# it back to aspen1 would be circular. Experiment and build trees are
# excluded by their CACHEDIR.TAG markers through the shared job's
# --exclude-caches, not by name.
{
  services.borgbackup.jobs.aspen1.exclude = [
    "/home/brittonr/models"
    "/home/brittonr/.rustup"
    "/home/brittonr/.elan"
    "/var/lib/radicle-backup"
    "/var/lib/qwen38-p150x2"
  ];
}
