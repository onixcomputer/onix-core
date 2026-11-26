{
  config,
  lib,
  pkgs,
  ...
}:
{
  clan.core.state = {
    networkmanager = lib.mkIf config.networking.networkmanager.enable {
      folders = [ "/etc/NetworkManager" ];
    };
    system.folders = [
      "/home"
      "/var"
      "/root"
    ];
  };

  services.borgbackup.jobs = {
    aspen1 = {
      # r[impl onix.backup.openssh_transport]
      # The existing host certificate names aspen1.clan, not its DNS aliases.
      environment.BORG_RSH = lib.mkForce (
        lib.escapeShellArgs [
          "ssh"
          "-i"
          config.clan.core.vars.generators.borgbackup.files."borgbackup.ssh".path
          "-o"
          "HostKeyAlias=aspen1.clan"
          "-o"
          "StrictHostKeyChecking=yes"
          "-o"
          "IdentitiesOnly=yes"
          "-o"
          "PasswordAuthentication=no"
          "-o"
          "BatchMode=yes"
        ]
      );

      preHook = lib.optionalString config.networking.networkmanager.enable ''
        # Wait for unmetered network (bounded: 30 attempts × 60s = 30 min max).
        # If network never becomes available/unmetered, skip this backup run —
        # the next timer invocation will retry.
        network_ready=false
        for _attempt in $(seq 1 30); do
          if ${pkgs.networkmanager}/bin/nm-online --quiet 2>/dev/null &&
             ! ${pkgs.networkmanager}/bin/nmcli --terse --fields GENERAL.METERED dev show 2>/dev/null | grep --quiet "yes"; then
            network_ready=true
            break
          fi
          echo "Waiting for unmetered network... ($_attempt/30)"
          sleep 60
        done

        if [ "$network_ready" = "false" ]; then
          echo "Timed out waiting for unmetered network after 30 minutes, skipping backup"
          exit 0
        fi
      '';
      # Local Borg on aspen1 keeps a compact 2-week fast-restore window now that
      # dual-account encrypted Restic on Google Drive retains 7d/4w/6m off-site.
      prune.keep = lib.mkForce {
        within = "1d";
        daily = 5;
        weekly = 2;
        monthly = 0;
      };
      # r[impl onix.backup.warning_tolerance]
      # Borg exits 1 on warnings such as "file changed while we backed it up".
      # Failing on them skipped the rename, prune and compact steps, so every
      # archive kept its .failed suffix and retention never ran. Errors
      # (exit 2) still fail the unit.
      failOnWarnings = false;
      # r[impl onix.backup.scope]
      # Honor standard cache tags, including repository-local Cargo targets.
      extraCreateArgs = [ "--exclude-caches" ];
      exclude = [
        "*.pyc"
        "*.o"
        "*/node_modules/*"
        "/home/*/.direnv"
        "/home/*/.cache"
        "/home/*/.cargo"
        "/home/*/.cargo-target"
        "/home/*/.cargo-target-*"
        "/home/*/.npm"
        "/home/*/.m2"
        "/home/*/.gradle"
        "/home/*/.clangd"
        "/home/*/go/"
        "/home/*/.local/share/Steam"
        "/home/*/.config/chromium"
        "/home/*/.mozilla/firefox/*/storage"
        "/mnt/gdrive-vault"
        "/var/lib/docker/"
        "/var/lib/containerd"
        "/var/lib/lemonade"
        "/var/lib/llamacpp"
        "/var/lib/diffusion-gemma"
        "/var/lib/private/ollama"
        "/var/lib/qwen38-p150x2"
        "/var/lib/rustfs*"
        "/var/log/journal"
        "/var/lib/systemd"
        "/var/cache"
        "/var/tmp"
        "/var/log"
        "/var/lib/postgresql"
      ];
    };
  };
}
