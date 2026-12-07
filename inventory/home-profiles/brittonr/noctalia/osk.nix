# On-screen keyboard for convertibles (wvkbd over the virtual-keyboard
# protocol, so it never competes with Earwig for the input-method slot).
#
# The onix-osk service starts hidden; `onix-osk show|hide|toggle` starts it
# on demand and signals it (SIGUSR2 show, SIGUSR1 hide, SIGRTMIN toggle).
# Hosts decide when the service runs (aspen3 starts it while its keyboard
# cover is detached); bar.nix adds a touch-sized toggle button when enabled.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.onix.osk;
  serviceName = "onix-osk.service";
  # wvkbd installs its signal handlers during startup; signalling before that
  # would terminate it, so `systemctl start` returns only after this delay.
  startupGraceSeconds = "0.5";

  onix-osk = pkgs.writeShellApplication {
    name = "onix-osk";
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      case "''${1:-toggle}" in
        show) signal=USR2 ;;
        hide) signal=USR1 ;;
        toggle) signal=RTMIN ;;
        *)
          echo "usage: onix-osk [show|hide|toggle]" >&2
          exit 2
          ;;
      esac
      systemctl --user start ${serviceName}
      pid="$(systemctl --user show -P MainPID ${serviceName})"
      if [ "''${pid:-0}" -eq 0 ]; then
        echo "onix-osk: ${serviceName} is not running" >&2
        exit 1
      fi
      kill -s "$signal" "$pid"
    '';
  };
in
{
  options.onix.osk = {
    enable = lib.mkEnableOption "the wvkbd on-screen keyboard and its Noctalia bar toggle";

    landscapeHeight = lib.mkOption {
      type = lib.types.ints.positive;
      default = 300;
      description = "wvkbd height in pixels while the output is landscape.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ onix-osk ];

    systemd.user.services.onix-osk = {
      Unit = {
        Description = "wvkbd on-screen keyboard";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${pkgs.wvkbd}/bin/wvkbd-mobintl --hidden -L ${toString cfg.landscapeHeight}";
        ExecStartPost = "${pkgs.coreutils}/bin/sleep ${startupGraceSeconds}";
        Restart = "on-failure";
      };
    };
  };
}
