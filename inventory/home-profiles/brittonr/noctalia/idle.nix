# Idle management with screensaver → dim → DPMS off → optional suspend chain.
#
# Uses swayidle (works with any Wayland compositor supporting
# ext-idle-notify-v1, including niri). Shows a fullscreen terminal
# screensaver before dimming/powering down monitors. Noctalia v5 already locks
# before sleep through its logind delay inhibitor (lockscreen.lock_before_suspend);
# locking on idle is opt-in per machine through onix.idle.lock.enable.
#
# Timeline (using timeouts from shared/base/timeouts.nix):
#   dim - screensaverGraceSeconds : screensaver launches (pipes-rs in fullscreen terminal)
#   dim                           : screen dims via brightnessctl
#   lock                          : Noctalia locks when onix.idle.lock.enable is true, then DPMS off
#   suspend                       : system suspends when onix.idle.suspend.enable is true
#                                   (only on battery when onix.idle.suspend.onBatteryOnly is set)
{
  pkgs,
  lib,
  config,
  ...
}:
let
  screensaverGraceSeconds = 30;
  restartDelaySeconds = 5;
  screensaverPipeCount = 5;
  screensaverPipeRate = "0.002";
  dimBrightnessPercent = 10;

  screensaverTimeout = config.timeouts.dim - screensaverGraceSeconds;
  dimTimeout = config.timeouts.dim;
  lockTimeout = config.timeouts.lock;
  dpmsTimeout = lockTimeout;
  suspendTimeout = config.timeouts.suspend;
  idleSuspendEnabled = config.onix.idle.suspend.enable;
  suspendOnBatteryOnly = config.onix.idle.suspend.onBatteryOnly;
  idleLockEnabled = config.onix.idle.lock.enable;
  lockCommand = "${lib.getExe' config.programs.noctalia.package "noctalia"} msg session lock";

  # Suspend unless an external supply (mains adapter or USB-C PD source) is
  # online. A missing or unreadable `online` attribute counts as offline, so
  # a battery-only machine still suspends; any online adapter keeps the
  # session awake for remote builds and inference.
  idle-suspend-on-battery = pkgs.writeShellApplication {
    name = "idle-suspend-on-battery";
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      power_supply_root="''${IDLE_SUSPEND_POWER_SUPPLY_ROOT:-/sys/class/power_supply}"
      for supply in "$power_supply_root"/*; do
        [ -r "$supply/type" ] || continue
        case "$(cat "$supply/type")" in
          Mains | USB | USB_C | USB_PD) ;;
          *) continue ;;
        esac
        if [ "$(cat "$supply/online" 2>/dev/null || echo 0)" = 1 ]; then
          echo "idle suspend skipped: $(basename "$supply") is online" >&2
          exit 0
        fi
      done
      exec systemctl suspend
    '';
  };
  suspendCommand =
    if suspendOnBatteryOnly then lib.getExe idle-suspend-on-battery else "systemctl suspend";

  # Launch screensaver in a fullscreen terminal window.
  # The window-rule in niri.nix matches app-id "screensaver" and
  # opens it fullscreen + floating.
  # Uses Rio when apps.terminal is rio (rio.nix already configures pure
  # OLED #000000 background and Plain mode), otherwise Kitty with inline
  # config overrides.
  screensaverCommand =
    if config.apps.terminal.name == "rio" then
      ''
        ${pkgs.rio}/bin/rio \
          --app-id screensaver \
          -e pipes-rs -p ${toString screensaverPipeCount} -r ${screensaverPipeRate} &
      ''
    else
      ''
        ${pkgs.kitty}/bin/kitty \
          --class screensaver \
          -o background=#000000 \
          -o window_padding_width=0 \
          -o hide_window_decorations=yes \
          -e pipes-rs -p ${toString screensaverPipeCount} -r ${screensaverPipeRate} &
      '';

  screensaver-start = pkgs.writeShellApplication {
    name = "screensaver-start";
    runtimeInputs = [
      pkgs.procps
      pkgs.pipes-rs
    ];
    text = ''
      # Don't stack screensavers
      pgrep -f "pipes-rs" >/dev/null && exit 0
      ${screensaverCommand}
    '';
  };

  screensaver-stop = pkgs.writeShellApplication {
    name = "screensaver-stop";
    runtimeInputs = [ pkgs.procps ];
    text = ''
      pkill -f "pipes-rs" 2>/dev/null || true
    '';
  };
in
{
  # r[impl onix.idle.lock]
  options.onix.idle.lock.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = ''
      Whether the swayidle service locks the Noctalia session at the `lock`
      idle timeout, before the displays power off, and on `loginctl
      lock-session`. Enable it on machines that leave the house.
    '';
  };

  options.onix.idle.suspend = {
    # r[onix.aspen3.power.idle]
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether the Noctalia swayidle service should suspend the system after the
        configured idle suspend timeout. Disable this on machines that must stay
        reachable for remote builds, model downloads, or inference services while
        still allowing screen dimming and DPMS power-off.
      '';
    };

    # r[onix.aspen3.power.idle.battery_only]
    onBatteryOnly = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Skip the idle suspend while any mains or USB power supply reports
        itself online, so an externally powered laptop only dims and powers
        off its displays. Has no effect unless `onix.idle.suspend.enable` is set.
      '';
    };
  };

  config = {
    home.packages = [
      pkgs.swayidle
      pkgs.pipes-rs
    ]
    ++ lib.optional (idleSuspendEnabled && suspendOnBatteryOnly) idle-suspend-on-battery;

    # swayidle as a systemd user service
    systemd.user.services.swayidle = {
      Unit = {
        Description = "Idle manager (screensaver, lock, DPMS)";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };

      Service = {
        Type = "simple";
        # -w = wait for command to finish before continuing idle timer
        ExecStart = builtins.concatStringsSep " " (
          [
            "${pkgs.swayidle}/bin/swayidle -w"

            # Screensaver — visual grace period before lock
            "timeout ${toString screensaverTimeout} '${lib.getExe screensaver-start}'"
            "resume '${lib.getExe screensaver-stop}'"

            # Dim screen
            "timeout ${toString dimTimeout} '${pkgs.brightnessctl}/bin/brightnessctl -s set ${toString dimBrightnessPercent}%'"
            "resume '${pkgs.brightnessctl}/bin/brightnessctl -r'"

            # Keep screensaver stopped once the long idle timeout is reached
            "timeout ${toString lockTimeout} '${lib.getExe screensaver-stop}'"
          ]
          ++ lib.optionals idleLockEnabled [
            # Lock before the displays go dark; `loginctl lock-session` locks too.
            "timeout ${toString lockTimeout} '${lockCommand}'"
            "lock '${lockCommand}'"
          ]
          ++ [
            # DPMS off
            "timeout ${toString dpmsTimeout} 'niri msg action power-off-monitors'"
          ]
          ++ lib.optionals idleSuspendEnabled [
            # Suspend (on battery only when onBatteryOnly is set)
            "timeout ${toString suspendTimeout} '${suspendCommand}'"
          ]
        );
        Restart = "on-failure";
        RestartSec = restartDelaySeconds;
      };

      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
