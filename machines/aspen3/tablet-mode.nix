# r[impl onix.aspen3.tablet_mode]
# Tablet mode follows the detachable keyboard cover (USB 0b05:1a30):
#   - udev runs aspen3-tablet-mode.service on every cover add/remove;
#   - the service writes "tablet" or "laptop" to /run/aspen3-tablet-mode/state
#     (only when it changes);
#   - brittonr's user manager watches that file and starts the wvkbd
#     on-screen keyboard (hidden; the bar's keyboard button or
#     `onix-osk show` reveals it) in tablet mode, and stops it in laptop mode.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  serviceName = "aspen3-tablet-mode";
  stateDirectory = "/run/${serviceName}";
  stateFile = "${stateDirectory}/state";
  coverVendor = "0b05";
  coverProduct = "1a30";
  systemctl = "${config.systemd.package}/bin/systemctl";

  detectMode = pkgs.writeShellApplication {
    name = serviceName;
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      sysfs="''${ASPEN3_TABLET_SYSFS:-/sys}"
      state_file="''${ASPEN3_TABLET_STATE:-${stateFile}}"

      mode=tablet
      for device in "$sysfs"/bus/usb/devices/*; do
        [ -r "$device/idVendor" ] && [ -r "$device/idProduct" ] || continue
        if [ "$(cat "$device/idVendor")" = ${coverVendor} ] &&
          [ "$(cat "$device/idProduct")" = ${coverProduct} ]; then
          mode=laptop
          break
        fi
      done

      if [ -r "$state_file" ] && [ "$(cat "$state_file")" = "$mode" ]; then
        exit 0
      fi
      mkdir -p "$(dirname "$state_file")"
      printf '%s\n' "$mode" >"$state_file.tmp"
      mv "$state_file.tmp" "$state_file"
      echo "keyboard cover: $mode mode"
    '';
  };

  # Runs in brittonr's user manager whenever the state file changes.
  syncKeyboard = pkgs.writeShellApplication {
    name = "${serviceName}-sync";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.libnotify
      pkgs.systemd
    ];
    text = ''
      # The keyboard is a Wayland client; outside a session there is nothing to do.
      systemctl --user is-active --quiet graphical-session.target || exit 0
      mode="$(cat ${stateFile} 2>/dev/null || echo laptop)"
      case "$mode" in
        tablet)
          systemctl --user start onix-osk.service
          notify-send -a "Tablet mode" -u low "Tablet mode" \
            "Keyboard cover detached. Tap the keyboard button in the bar to type."
          ;;
        *) systemctl --user stop onix-osk.service ;;
      esac
    '';
  };
in
{
  # Pen sketch + voice -> staged Cairn change and onix-deck Decision Card.
  imports = [ ./sketch-to-swarm.nix ];

  # The cover's PRODUCT is "<vendor>/<product>/<bcdDevice>" without leading zeros.
  services.udev.extraRules = ''
    ACTION=="add|remove", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ENV{PRODUCT}=="${lib.removePrefix "0" coverVendor}/${coverProduct}/*", RUN+="${systemctl} --no-block start ${serviceName}.service"
  '';

  systemd.tmpfiles.settings."10-${serviceName}".${stateDirectory}.d = {
    mode = "0755";
    user = "root";
    group = "root";
  };

  systemd.services.${serviceName} = {
    description = "Record whether the aspen3 keyboard cover is attached";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-tmpfiles-setup.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe detectMode;
    };
  };

  home-manager.users.brittonr = {
    onix.osk.enable = true;

    systemd.user = {
      paths.${serviceName} = {
        Unit.Description = "Watch the aspen3 keyboard cover state";
        Path.PathChanged = stateFile;
        Install.WantedBy = [ "default.target" ];
      };

      services.${serviceName} = {
        Unit = {
          Description = "Start or stop the on-screen keyboard for tablet mode";
          After = [ "graphical-session.target" ];
          PartOf = [ "graphical-session.target" ];
        };
        Service = {
          Type = "oneshot";
          ExecStart = lib.getExe syncKeyboard;
        };
        # Apply the current mode when the session starts, too.
        Install.WantedBy = [ "graphical-session.target" ];
      };
    };
  };
}
