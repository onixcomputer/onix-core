# Ambient context + taste distillation: `onix-ctx`, `onix-ask`, `onix-taste`.
#
# Stdlib Python in ./ambient-context/, byte-compiled at build time so a syntax
# error fails the build. Taste events live in
# ~/.local/state/onix-mneme/taste-events.jsonl; distilled rules go to mneme.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  inherit (pkgs.stdenv.hostPlatform) isLinux;
  python = pkgs.python3;

  src = pkgs.runCommand "onix-ambient-context-src" { } ''
    cp -r ${./ambient-context} "$out"
    chmod -R u+w "$out"
    ${lib.getExe python} -m py_compile "$out"/*.py
  '';

  mkTool =
    name: script: runtimeInputs:
    pkgs.writeShellApplication {
      inherit name runtimeInputs;
      text = ''exec ${lib.getExe python} ${src}/${script} "$@"'';
    };

  probes = [ pkgs.git ] ++ lib.optionals isLinux [ pkgs.wl-clipboard ];
  onix-ctx = mkTool "onix-ctx" "onix_ctx.py" probes;
  onix-ask = mkTool "onix-ask" "onix_ask.py" probes;
  onix-taste = mkTool "onix-taste" "onix_taste.py" [ pkgs.git ];
in
{
  home.packages = [
    onix-ctx
    onix-ask
    onix-taste
  ];

  xdg.configFile."onix/workflows/ambient/taste-distill.ncl".text =
    builtins.readFile "${inputs.self}/workflows/ambient/taste-distill.ncl";

  systemd.user = lib.mkIf isLinux {
    services.onix-taste-distill = {
      Unit.Description = "Distill new taste events into mneme rules and emit decision cards";
      Service = {
        Type = "oneshot";
        # mneme is user-installed under ~/.local/bin.
        Environment = [
          "PATH=%h/.local/bin:${config.home.profileDirectory}/bin:/run/current-system/sw/bin"
        ];
        ExecStart = "${lib.getExe onix-taste} sync --if-new";
        Nice = 10;
        TimeoutStartSec = "5min";
      };
    };

    timers.onix-taste-distill = {
      Unit.Description = "Daily taste distillation";
      Timer = {
        OnCalendar = "daily";
        Persistent = true;
        RandomizedDelaySec = "30min";
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
