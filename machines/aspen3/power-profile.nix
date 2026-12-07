# r[impl onix.aspen3.power.profile]
# Follow the power source with power-profiles-daemon:
#   USB4 device authorized and external power  -> performance (eGPU dock)
#   external power or USB4 device only         -> balanced
#   battery, nothing docked                     -> power-saver
#
# udev starts the oneshot on every mains/USB-PD supply change and every
# Thunderbolt/USB4 device arrival or removal; it also runs once at boot.
# The profile is only written when the computed source state changes, so a
# profile picked by hand holds until the next plug or dock transition.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  serviceName = "aspen3-power-profile";
  stateDirectory = "/run/${serviceName}";
  powerProfilesPackage = config.services.power-profiles-daemon.package;
  systemctl = "${config.systemd.package}/bin/systemctl";

  selectProfile = pkgs.writeShellApplication {
    name = serviceName;
    runtimeInputs = [
      pkgs.coreutils
      powerProfilesPackage
    ];
    text = ''
      sysfs="''${ASPEN3_POWER_SYSFS:-/sys}"
      state_file="''${ASPEN3_POWER_STATE:-${stateDirectory}/last}"

      external=0
      for supply in "$sysfs"/class/power_supply/*; do
        [ -r "$supply/type" ] || continue
        case "$(cat "$supply/type")" in
          Mains | USB | USB_C | USB_PD) ;;
          *) continue ;;
        esac
        if [ "$(cat "$supply/online" 2>/dev/null || echo 0)" = 1 ]; then
          external=1
        fi
      done

      # Router N-0 is the host controller itself; N-M with M > 0 is an
      # attached device (the DEG2 eGPU dock), and names with ':' are
      # retimers or XDomain services.
      docked=0
      for device in "$sysfs"/bus/thunderbolt/devices/*-*; do
        name="$(basename "$device")"
        case "$name" in
          *:* | *-0) continue ;;
        esac
        if [ "$(cat "$device/authorized" 2>/dev/null || echo 0)" = 1 ]; then
          docked=1
        fi
      done

      if [ "$external" = 1 ] && [ "$docked" = 1 ]; then
        profile=performance
      elif [ "$external" = 1 ] || [ "$docked" = 1 ]; then
        profile=balanced
      else
        profile=power-saver
      fi

      source_state="external=$external docked=$docked profile=$profile"
      if [ -r "$state_file" ] && [ "$(cat "$state_file")" = "$source_state" ]; then
        echo "unchanged: $source_state"
        exit 0
      fi

      powerprofilesctl set "$profile"
      mkdir -p "$(dirname "$state_file")"
      printf '%s\n' "$source_state" >"$state_file"
      echo "applied: $source_state"
    '';
  };
in
{
  assertions = [
    {
      assertion = config.services.power-profiles-daemon.enable;
      message = "${serviceName} drives power-profiles-daemon, which must be enabled on aspen3.";
    }
  ];

  services.udev.extraRules = ''
    # Re-evaluate the power profile when an adapter comes or goes, or a USB4 device is (de)authorized.
    SUBSYSTEM=="power_supply", ATTR{type}=="Mains|USB", RUN+="${systemctl} --no-block start ${serviceName}.service"
    SUBSYSTEM=="thunderbolt", ENV{DEVTYPE}=="thunderbolt_device", ACTION=="add|remove|change", RUN+="${systemctl} --no-block start ${serviceName}.service"
  '';

  systemd.services.${serviceName} = {
    description = "Match the power profile to AC and USB4 dock state";
    after = [ "power-profiles-daemon.service" ];
    wants = [ "power-profiles-daemon.service" ];
    wantedBy = [ "multi-user.target" ];
    # A oneshot without RemainAfterExit returns to inactive, so each udev
    # trigger runs it again.
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe selectProfile;
      RuntimeDirectory = serviceName;
      RuntimeDirectoryPreserve = true;
    };
  };
}
