# Regression checks for the declarative AirPlay sender + receiver tag
# (`inventory/tags/airplay.nix`) on real fleet hosts (`britton-desktop`, `aspen3`).
{
  self,
  pkgs,
  lib,
  system,
  ...
}:
let
  targetHosts = [
    "britton-desktop"
    "aspen3"
  ];

  hasPackage =
    packages: expectedName:
    builtins.any (
      pkg:
      let
        pname = pkg.pname or "";
        name = lib.getName pkg;
      in
      pname == expectedName || name == expectedName || lib.hasSuffix "-${expectedName}" name
    ) packages;

  mkHostCheck =
    hostName:
    let
      cfg = self.nixosConfigurations.${hostName}.config;
      avahi = cfg.services.avahi;
      raopModules = cfg.services.pipewire.extraConfig.pipewire."10-airplay-raop"."context.modules" or [ ];
      nqptp = cfg.systemd.services.nqptp or null;
      shairport = cfg.systemd.user.services.shairport-sync or null;
      shairportExec = if shairport != null then shairport.serviceConfig.ExecStart or "" else "";
      shairportConfParts = lib.splitString " -c " shairportExec;
      shairportConfPath =
        if builtins.length shairportConfParts == 2 then builtins.elemAt shairportConfParts 1 else null;
      systemPackages = cfg.environment.systemPackages;
      fw = cfg.networking.firewall;
      expectedTcpPorts = [
        5000
        7000
        7001
        7002
        7100
      ];
      expectedUdpPorts = [
        319
        320
        5353
      ];
      expectedUdpRanges = [
        {
          from = 6001;
          to = 6011;
        }
        {
          from = 7000;
          to = 7002;
        }
      ];

      assertions = [
        {
          name = "${hostName}: Avahi mDNS enables userServices and address publishing";
          condition = avahi.enable && avahi.publish.enable && avahi.publish.userServices && avahi.publish.addresses;
        }
        {
          name = "${hostName}: PipeWire RAOP config loads libpipewire-module-raop-discover";
          condition = builtins.any (m: (m.name or "") == "libpipewire-module-raop-discover") raopModules;
        }
        {
          name = "${hostName}: nqptp system service is configured with DynamicUser and CAP_NET_BIND_SERVICE";
          condition =
            nqptp != null
            && builtins.elem "multi-user.target" (nqptp.wantedBy or [ ])
            && builtins.elem "network-online.target" (nqptp.after or [ ])
            && lib.hasSuffix "/bin/nqptp" (nqptp.serviceConfig.ExecStart or "")
            && (nqptp.serviceConfig.DynamicUser or false)
            && builtins.elem "CAP_NET_BIND_SERVICE" (nqptp.serviceConfig.AmbientCapabilities or [ ])
            && builtins.elem "CAP_NET_BIND_SERVICE" (nqptp.serviceConfig.CapabilityBoundingSet or [ ])
            && (nqptp.serviceConfig.Restart or "") == "on-failure";
        }
        {
          name = "${hostName}: shairport-sync user service runs after PipeWire with generated config";
          condition =
            shairport != null
            && builtins.elem "default.target" (shairport.wantedBy or [ ])
            && builtins.elem "pipewire.service" (shairport.after or [ ])
            && builtins.elem "wireplumber.service" (shairport.after or [ ])
            && builtins.elem "network-online.target" (shairport.after or [ ])
            && builtins.elem "pipewire.service" (shairport.wants or [ ])
            && lib.hasInfix "/bin/shairport-sync -c " shairportExec
            && shairportConfPath != null
            && (shairport.serviceConfig.Restart or "") == "on-failure";
        }
        {
          name = "${hostName}: installs uxplay, doubletake, pyatv, and airplay-rx packages";
          condition =
            hasPackage systemPackages "uxplay"
            && hasPackage systemPackages "doubletake"
            && hasPackage systemPackages "pyatv"
            && hasPackage systemPackages "airplay-rx";
        }
        {
          name = "${hostName}: firewall opens required AirPlay TCP/UDP ports and ranges";
          condition =
            lib.all (port: builtins.elem port fw.allowedTCPPorts) expectedTcpPorts
            && lib.all (port: builtins.elem port fw.allowedUDPPorts) expectedUdpPorts
            && lib.all (range: builtins.elem range fw.allowedUDPPortRanges) expectedUdpRanges;
        }
      ];
    in
    {
      inherit hostName assertions shairportConfPath;
    };

  hostChecks = map mkHostCheck targetHosts;
  failedAssertions = lib.concatMap (
    host: lib.filter (assertion: !assertion.condition) host.assertions
  ) hostChecks;
in
{
  checks = lib.optionalAttrs (system == "x86_64-linux") {
    airplay-generated = pkgs.runCommand "airplay-generated-checks" { } ''
      ${lib.optionalString (failedAssertions != [ ]) ''
        echo "AirPlay configuration checks failed:" >&2
        printf '  - %s\n' ${lib.escapeShellArgs (map (assertion: assertion.name) failedAssertions)} >&2
        exit 1
      ''}

      ${lib.concatMapStringsSep "\n" (host: ''
        conf=${lib.escapeShellArg host.shairportConfPath}
        test -f "$conf"
        grep -Fq 'output_backend="pipewire"' "$conf" || {
          echo "${host.hostName}: shairport-sync config missing pipewire backend" >&2
          cat "$conf" >&2
          exit 1
        }
        grep -Fq 'name="${host.hostName}"' "$conf" || {
          echo "${host.hostName}: shairport-sync config missing hostname" >&2
          cat "$conf" >&2
          exit 1
        }
      '') hostChecks}

      echo "AirPlay checks passed for: ${lib.concatStringsSep ", " targetHosts}" > "$out"
    '';
  };
}
