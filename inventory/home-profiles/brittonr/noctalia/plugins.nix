# Noctalia v5 plugins: Luau entries under a plugin.toml manifest, discovered
# through `[[plugins.source]]` entries and activated by `[plugins].enabled`.
#
# Both sources are immutable store paths (`kind = "path"`), which Noctalia
# treats read-only: Mic92/noctalia-plugins from the flake input, and the local
# ./plugins directory with the store paths of the companion commands
# substituted into its manifests.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cockpit = config.onix.cockpit.packages;
  deck = config.onix.deck.packages;
  rexNiri = config.onix.rexNiri.packages;
  onixThemePkg = config.onix.theme.package;

  localPlugins = pkgs.runCommand "noctalia-plugins-brittonr" { } ''
    cp -r ${./plugins} "$out"
    chmod -R u+w "$out"
    substituteInPlace "$out/fleet-cockpit/plugin.toml" \
      --replace-fail @fleetCockpitStatus@ ${lib.getExe cockpit.fleet-cockpit-status} \
      --replace-fail @onixJump@ ${lib.getExe cockpit.onix-jump} \
      --replace-fail @onixDeck@ ${lib.getExe deck.onix-deck} \
      --replace-fail @onixMenu@ ${lib.getExe cockpit.onix-menu} \
      --replace-fail @onixTheme@ ${lib.getExe onixThemePkg} \
      --replace-fail @onixKeys@ ${lib.getExe cockpit.onix-keys}
    substituteInPlace "$out/rex-fleet/plugin.toml" \
      --replace-fail @rexNiri@ ${lib.getExe' rexNiri.rex-niri "rex-niri"}
  '';

  sshAskpassPkg =
    inputs.noctalia-plugins.packages.${pkgs.stdenv.hostPlatform.system}.noctalia-ssh-askpass;
in
{
  # Companion binaries for plugins that need them
  home.packages = [
    sshAskpassPkg
  ];

  programs.noctalia.settings.plugins = {
    # Plugin code comes from the store; never pull git sources in the background.
    auto_update = "none";
    enabled = [
      "brittonr/fleet-cockpit"
      "brittonr/rex-fleet"
      "mic92/rbw-provider"
      "mic92/ssh-askpass"
    ];
    source = [
      {
        name = "brittonr";
        kind = "path";
        location = "${localPlugins}";
        enabled = true;
      }
      {
        name = "mic92";
        kind = "path";
        location = "${inputs.noctalia-plugins}";
        enabled = true;
      }
    ];
  };
}
