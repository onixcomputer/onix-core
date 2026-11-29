# The native boot hook must never target an unadmitted disk identity.
{ pkgs, lib, ... }:
let
  admission =
    device:
    let
      policy = import ../inventory/tags/kindling-spark/native-root.nix {
        inherit pkgs lib;
        config.fileSystems."/".device = device;
      };
    in
    (builtins.elemAt policy.assertions 0).assertion;
  fixtures = [
    {
      name = "filesystem UUID";
      device = "/dev/disk/by-uuid/12345678-1234-1234-1234-123456789abc";
      accepted = true;
    }
    {
      name = "generic device path";
      device = "/dev/nvme0n1p2";
      accepted = false;
    }
    {
      name = "empty UUID";
      device = "/dev/disk/by-uuid/";
      accepted = false;
    }
    {
      name = "shell syntax in UUID";
      device = "/dev/disk/by-uuid/12345678-1234-1234-1234-123456789abc;reboot";
      accepted = false;
    }
  ];
  failed = builtins.filter (fixture: admission fixture.device != fixture.accepted) fixtures;
in
{
  checks.spark-native-root-admission = pkgs.runCommand "spark-native-root-admission" { } ''
    ${lib.optionalString (failed != [ ]) ''
      printf '%s\n' ${lib.escapeShellArgs (map (fixture: fixture.name) failed)} >&2
      exit 1
    ''}
    touch "$out"
  '';
}
