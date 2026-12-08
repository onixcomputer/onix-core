{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  rex = inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;
  tailscaleEnabled = config.services.tailscale.enable or false;
  hasBrittonr = config.users.users ? brittonr;
  tailscaleServeEnabled = tailscaleEnabled && hasBrittonr;
  tailscaleServePort = 7443;

  rexTailscaleServe = pkgs.writeShellApplication {
    name = "rex-tailscale-serve";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      config.services.tailscale.package
    ];
    text = ''
      uid="$(id -u brittonr)"
      for _ in $(seq 1 30); do
        if tailscale status --peers=false --json 2>/dev/null | jq -e '.BackendState == "Running"' >/dev/null 2>&1; then
          exec tailscale serve --bg --https=${toString tailscaleServePort} "unix:/run/user/''${uid}/rex/tailnet.sock"
        fi
        sleep 1
      done
      echo "rex-tailscale-serve: tailscale is not running after 30s" >&2
      exit 1
    '';
  };
in
{
  # r[impl onix.rex.personal-server]
  environment.systemPackages = [ rex ];
  users.users.brittonr.linger = true;

  systemd.user.services.rex = {
    description = "Rex personal terminal server";
    path = [ "/run/current-system/sw" ];
    wantedBy = [ "default.target" ];
    unitConfig.ConditionUser = "brittonr";
    environment = {
      # Keep SSH to machines without xterm-rex working without changing ssh_config.
      REX_TERM = "xterm-256color";
      GODEBUG = "";
      REX_CGROUP_DELEGATED = "1";
    };
    serviceConfig = {
      Type = "notify";
      ExecStart = "${lib.getExe rex} server run${lib.optionalString tailscaleEnabled " --extra-listen tailnet-serve://%t/rex/tailnet.sock"}";
      Restart = "on-failure";
      RestartSec = "5s";
      KillMode = "mixed";
      OOMPolicy = "continue";
      Delegate = true;
      DelegateSubgroup = "server";
    };
  };

  systemd.services.rex-tailscale-serve = lib.mkIf tailscaleServeEnabled {
    description = "Expose personal Rex server via host Tailscale Serve (:${toString tailscaleServePort})";
    after = [
      "tailscaled.service"
      "network-online.target"
      # Run after host-specific Serve owners so :7443 layers onto their config.
      "collie-serve.service"
      "searxng-serve.service"
    ];
    wants = [
      "tailscaled.service"
      "network-online.target"
    ];
    partOf = [ "collie-serve.service" ];
    wantedBy = [
      "multi-user.target"
      "collie-serve.service"
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = lib.getExe rexTailscaleServe;
      Restart = "on-failure";
      RestartSec = "10s";
    };
  };
}
