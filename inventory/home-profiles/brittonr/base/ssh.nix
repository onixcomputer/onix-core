# SSH config — thin stub over ssh.ncl.
#
# Data and contracts live in ssh.ncl.
# This module wires the validated data into home-manager's
# programs.ssh options.
args@{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  wasm = import "${inputs.self}/lib/wasm.nix" {
    plugins = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.wasm-plugins;
  };
  data = wasm.evalNickelFile (args.sshNickelFile or ./ssh.ncl);

  mkDefaultSettings = defaults: {
    AddKeysToAgent = defaults.addKeysToAgent;
    Compression = defaults.compression;
    ForwardAgent = defaults.forwardAgent;
    ServerAliveInterval = defaults.serverAliveInterval;
    ServerAliveCountMax = defaults.serverAliveCountMax;
    ControlMaster = defaults.controlMaster;
    ControlPersist = defaults.controlPersist;
    ControlPath = defaults.controlPath;
  };

  mkHostSettings =
    _name: block:
    lib.filterAttrs (_: value: value != null) {
      HostName = block.hostname or null;
      User = block.user or null;
      IdentityFile = block.identityFile or data.identityFile;
      IdentitiesOnly = block.identitiesOnly or true;
      HostKeyAlias = block.hostKeyAlias or null;
      AddKeysToAgent = block.addKeysToAgent or null;
      Compression = block.compression or null;
      ForwardAgent = block.forwardAgent or null;
      ServerAliveInterval = block.serverAliveInterval or null;
      ServerAliveCountMax = block.serverAliveCountMax or null;
      ControlMaster = block.controlMaster or null;
      ControlPersist = block.controlPersist or null;
      ControlPath = block.controlPath or null;
    };

  hostSettings = builtins.mapAttrs mkHostSettings data.hosts;
in
{
  services.ssh-agent.enable = true;

  # ssh does not create the ControlPath directory; keep it private.
  home.activation.sshControlDir = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run mkdir -p -m 700 "$HOME/.ssh/control"
  '';

  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;
    extraConfig = ''
      IdentityFile ${data.identityFile}
      AddressFamily inet
      Include ~/.ssh/tailscale_hosts
    '';

    settings = {
      "*" = mkDefaultSettings data.defaults;
    }
    // hostSettings;
  };
}
