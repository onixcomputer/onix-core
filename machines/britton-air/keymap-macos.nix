# AeroSpace tiling on britton-air — thin stub over aerospace-keybinds.ncl.
#
# Bindings live in aerospace-keybinds.ncl, which projects the shared
# keymap.ncl onto AeroSpace so the laptop's window-management chords match
# aspen3's Niri. This module resolves @placeholder@ tokens to macOS bundles
# and store paths and renders services.aerospace's binding table.
#
# AeroSpace needs the Accessibility permission, granted once in System
# Settings → Privacy & Security → Accessibility after the first activation.
#
# r[impl onix.britton-air.aerospace-keymap]
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # britton-air's own Nix has no builtins.wasm, so this flake is evaluated on
  # britton-desktop (AGENTS.md); use the evaluator's plugins, as
  # niri-keybinds.nix does.
  wasm = import "${inputs.self}/lib/wasm.nix" {
    plugins = inputs.self.packages.x86_64-linux.wasm-plugins;
  };
  data = wasm.evalNickelFile ./aerospace-keybinds.ncl;

  # apps.ncl names the preferred applications; map each to how macOS starts
  # it. The terminal comes from the pinned package set (kitty is substituted
  # from cache.nixos.org). The browser is not built for Darwin here, so start
  # the installed bundle by name and fall back to Safari when it is absent.
  terminalBundles = {
    kitty = "${pkgs.kitty}/Applications/kitty.app";
  };
  browserBundles = {
    librewolf = "LibreWolf";
  };
  appFor =
    kind: table:
    table.${data.apps.${kind}}
      or (throw "keymap-macos: no macOS ${kind} mapping for apps.ncl's ${data.apps.${kind}}");

  hud = config.onix.airHud.packages;
  subs = {
    "@terminal@" = "/usr/bin/open -na ${appFor "terminal" terminalBundles}";
    "@browser@" = "/usr/bin/open -na ${appFor "browser" browserBundles} || /usr/bin/open -na Safari";
    "@sysmon@" = lib.getExe pkgs.${data.apps.sysmon};
    "@onix-jump@" = lib.getExe hud.onix-jump-macos;
    "@onix-flow@" = lib.getExe hud.onix-flow-macos;
  };
  resolve = lib.replaceStrings (builtins.attrNames subs) (builtins.attrValues subs);

  keys = map (binding: binding.key) data.bindings;
  bindings = builtins.listToAttrs (
    map (binding: lib.nameValuePair binding.key (resolve binding.command)) data.bindings
  );
in
{
  assertions = [
    {
      assertion = lib.length keys == lib.length (lib.unique keys);
      message = "keymap-macos: duplicate AeroSpace chords: ${
        toString (lib.filter (key: lib.count (k: k == key) keys > 1) (lib.unique keys))
      }";
    }
    {
      assertion = !(config.services.aerospace.settings.mode.main.binding ? ${data.herdrPrefix});
      message = "keymap-macos: ${data.herdrPrefix} is Herdr's terminal prefix and must stay unbound";
    }
  ];

  services.aerospace = {
    enable = true;
    settings = {
      mode.main.binding = bindings;
    };
  };
}
