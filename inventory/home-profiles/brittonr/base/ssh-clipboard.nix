{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (pkgs.stdenv.hostPlatform) isLinux;

  # Peers run `$HOME/.local/bin/ssh-clipboard bridge` over SSH, and the
  # tool's self-updater replaces that file in place.
  bridgePath = "${config.home.homeDirectory}/.local/bin/ssh-clipboard";
  profileBinary = "${config.home.profileDirectory}/bin/ssh-clipboard";

  # Stable ExecStart for the tool-owned unit. `ssh-clipboard service install`
  # canonicalizes its binary, so a Nix-installed copy writes a store path into
  # ExecStart that dies with the next garbage collection (status 203/EXEC).
  # Prefer the self-updated bridge binary, fall back to this generation's
  # package, and exit 75 (no restart, not failed) without a display so
  # headless hosts stay clean instead of crash-looping into start-limit-hit.
  launcher = pkgs.writeShellApplication {
    name = "ssh-clipboard-launch";
    text = ''
      if [ -z "''${WAYLAND_DISPLAY:-}" ] && [ -z "''${DISPLAY:-}" ]; then
        echo "ssh-clipboard: no graphical session; not starting the daemon" >&2
        exit 75
      fi
      bridge="$HOME/.local/bin/ssh-clipboard"
      if [ -x "$bridge" ]; then
        exec "$bridge" "$@"
      fi
      exec ${lib.getExe pkgs.ssh-clipboard} "$@"
    '';
  };
in
{
  # ssh-clipboard: native clipboard sync over peer-to-peer SSH. Nix provides
  # the binary; the per-user unit/LaunchAgent, peer mesh (`ssh-clipboard
  # setup`), and the ~/.local/bin/ssh-clipboard bridge are self-managed by the
  # tool — its updater rewrites that binary in place, so home-manager must not
  # claim it: a contested path churns backups and aborts every HM switch.
  config = lib.mkMerge [
    {
      home.packages = [ pkgs.ssh-clipboard ];

      # Seed the bridge only when it is missing or dangling (a GC'd store
      # path), pointing at the stable per-user profile. A real file written by
      # the updater is never touched.
      home.activation.sshClipboardBridge = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        bridge=${lib.escapeShellArg bridgePath}
        if [[ ! -e $bridge ]]; then
          run mkdir -p "$(dirname "$bridge")"
          run ln -sfn ${lib.escapeShellArg profileBinary} "$bridge"
        fi
      '';
    }

    # The tool owns ~/.config/systemd/user/ssh-clipboard.service; a drop-in
    # overrides only what must be stable and never contests that file.
    (lib.mkIf isLinux {
      xdg.configFile = {
        "systemd/user/ssh-clipboard.service.d/50-onix-session.conf".text = ''
          [Unit]
          PartOf=graphical-session.target

          [Service]
          ExecStart=
          ExecStart=${lib.getExe launcher} daemon
          SuccessExitStatus=75
          RestartPreventExitStatus=75
        '';

        # The unit is WantedBy=default.target, which starts before the
        # compositor imports WAYLAND_DISPLAY; start it again with the session.
        "systemd/user/graphical-session.target.d/50-ssh-clipboard.conf".text = ''
          [Unit]
          Wants=ssh-clipboard.service
        '';
      };

      # Clear a start-limit-hit left by a stale ExecStart and start the
      # daemon when this switch runs inside a graphical session.
      home.activation.startSshClipboard = lib.hm.dag.entryAfter [ "reloadSystemd" ] ''
        if [[ -f $HOME/.config/systemd/user/ssh-clipboard.service ]]; then
          systemctl=${lib.escapeShellArg config.systemd.user.systemctlPath}
          export XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
          run "$systemctl" --user reset-failed ssh-clipboard.service 2>/dev/null || true
          manager_env=$("$systemctl" --user show-environment 2>/dev/null || true)
          if grep -Eq '^(WAYLAND_DISPLAY|DISPLAY)=.' <<<"$manager_env"; then
            if ! run "$systemctl" --user start ssh-clipboard.service; then
              warnEcho "ssh-clipboard.service did not start; run: onix-doctor"
            fi
          fi
        fi
      '';
    })
  ];
}
