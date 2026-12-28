# Niri keybindings — thin stub over niri-keybinds.ncl.
#
# Binding definitions live in niri-keybinds.ncl.
# This module applies host-effective filtering (e.g. Earwig dictation),
# resolves @placeholder@ tokens to store paths (adapting terminal flags for
# Rio vs Kitty), and renders either the KDL `binds { ... }` block (default
# `format = "kdl"`) or the exact host-effective structured data/JSON
# (`format = "data"` / `"json"`) for `onix-keys` so Niri KDL and the
# cheatsheet can never drift.
{
  inputs,
  config,
  pkgs,
  brightnessTarget ? "current",
  earwigPackage ? null,
  format ? "kdl",
}:
let
  plugins = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.wasm-plugins;
  wasm = import "${inputs.self}/lib/wasm.nix" { inherit plugins; };
  data = wasm.evalNickelFile ./niri-keybinds.ncl;

  effectiveData = if earwigPackage != null then data else builtins.removeAttrs data [ "dictation" ];

  subs = {
    "@terminal@" = config.apps.terminal.command;
    "@browser@" = config.apps.browser.command;
    "@fileManager@" = config.apps.fileManager.command;
    "@sysmon@" = config.apps.sysmon.command;
    "@xcwd@" = "${pkgs.xcwd}/bin/xcwd";
    "@noctalia-shell@" = "noctalia";
    "@brightness-target@" = brightnessTarget;
  }
  // pkgs.lib.optionalAttrs (earwigPackage != null) {
    "@earwig@" = pkgs.lib.getExe earwigPackage;
  };

  resolve =
    s:
    builtins.foldl' (acc: key: builtins.replaceStrings [ key ] [ subs.${key} ] acc) s (
      builtins.attrNames subs
    );

  # Render a single action binding to KDL
  renderAction =
    b:
    let
      actionStr = if b ? args then "${b.action} ${b.args};" else "${b.action};";
    in
    "${b.key} { ${actionStr} }";

  isRio = config.apps.terminal.name == "rio";

  # Translate terminal-specific CLI flags so niri-keybinds.ncl stays
  # terminal-agnostic while hosts can run either Kitty or Rio:
  #   - Rio requires `--working-dir <dir>` (not `--directory`)
  #   - Rio requires `-e <cmd> [args...]` (bare command args are rejected)
  adaptSpawnForTerminal =
    spawn:
    if !isRio then
      spawn
    else if
      builtins.length spawn == 3
      && builtins.elemAt spawn 0 == "sh"
      && builtins.elemAt spawn 1 == "-c"
      && pkgs.lib.hasPrefix "@terminal@ --directory $(@xcwd@)" (builtins.elemAt spawn 2)
    then
      let
        shellCmd = builtins.elemAt spawn 2;
        suffix = pkgs.lib.removePrefix "@terminal@ --directory $(@xcwd@)" shellCmd;
        rioShellCmd =
          if suffix == "" then
            "@terminal@ --working-dir $(@xcwd@)"
          else
            "@terminal@ --working-dir $(@xcwd@) -e${suffix}";
      in
      [
        "sh"
        "-c"
        rioShellCmd
      ]
    else if
      builtins.length spawn > 1
      && builtins.head spawn == "@terminal@"
      && builtins.elemAt spawn 1 != "-e"
      && builtins.elemAt spawn 1 != "--command"
    then
      [
        (builtins.head spawn)
        "-e"
      ]
      ++ builtins.tail spawn
    else
      spawn;

  # Render a single spawn binding to KDL
  renderSpawn =
    b:
    let
      spawnArgs = adaptSpawnForTerminal b.spawn;
      args = builtins.concatStringsSep " " (map (a: ''"${resolve a}"'') spawnArgs);
    in
    "${b.key} { spawn ${args}; }";

  # Render a raw binding to KDL
  renderRaw =
    b:
    let
      # Unescape %% back to % for KDL output
      rawStr = builtins.replaceStrings [ "%%" ] [ "%" ] b.raw;
    in
    "${b.key} { ${rawStr}; }";

  actionGroupNames = [
    "windowManagement"
    "focusNav"
    "moveNav"
    "monitorNav"
    "monitorMove"
    "columns"
    "workspaceFocus"
    "workspaceMove"
    "captureActions"
  ];

  spawnGroupNames = [
    "windowManagementSpawn"
    "applications"
    "noctalia"
    "media"
    "capture"
    "cockpit"
    "rex"
    "continuity"
  ]
  ++ pkgs.lib.optional (earwigPackage != null) "dictation";

  rawGroupNames = [
    "resize"
  ];

  renderedGroupNames = actionGroupNames ++ spawnGroupNames ++ rawGroupNames;
  unrenderedGroups = builtins.filter (g: !(builtins.elem g renderedGroupNames)) (
    builtins.attrNames effectiveData
  );

  # Collect all host-effective binding groups and render
  actionGroups = map (g: effectiveData.${g}) actionGroupNames;
  spawnGroups = map (g: effectiveData.${g}) spawnGroupNames;
  rawGroups = map (g: effectiveData.${g}) rawGroupNames;

  allActions = builtins.concatLists actionGroups;
  allSpawns = builtins.concatLists spawnGroups;
  allRaws = builtins.concatLists rawGroups;

  indent = "      ";
  lines =
    (map (b: "${indent}${renderAction b}") allActions)
    ++ (map (b: "${indent}${renderSpawn b}") allSpawns)
    ++ (map (b: "${indent}${renderRaw b}") allRaws);
in
assert pkgs.lib.assertMsg (unrenderedGroups == [ ])
  "niri-keybinds.nix: unrendered groups in niri-keybinds.ncl: ${builtins.concatStringsSep ", " unrenderedGroups}";
if format == "data" then
  effectiveData
else if format == "json" then
  builtins.toJSON effectiveData
else if format == "kdl" then
  ''
      binds {
    ${builtins.concatStringsSep "\n" lines}
      }
  ''
else
  throw "niri-keybinds.nix: unknown format '${format}' (expected kdl, data, or json)"
