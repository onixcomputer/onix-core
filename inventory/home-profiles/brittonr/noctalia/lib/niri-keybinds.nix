# Niri keybindings — thin stub over niri-keybinds.ncl.
#
# Binding definitions live in niri-keybinds.ncl.
# This module resolves @placeholder@ tokens to store paths and
# renders the structured bindings to a KDL string for niri.
{
  inputs,
  config,
  pkgs,
  brightnessTarget ? "current",
  earwigPackage ? null,
}:
let
  plugins = inputs.self.packages.x86_64-linux.wasm-plugins;
  wasm = import "${inputs.self}/lib/wasm.nix" { inherit plugins; };
  data = wasm.evalNickelFile ./niri-keybinds.ncl;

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

  # Collect all binding groups and render
  actionGroups = map (g: data.${g}) [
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

  spawnGroups = map (g: data.${g}) [
    "windowManagementSpawn"
    "applications"
    "noctalia"
    "media"
    "capture"
    "cockpit"
    "rex"
  ];

  rawGroups = map (g: data.${g}) [
    "resize"
  ];

  allActions = builtins.concatLists actionGroups;
  allSpawns =
    builtins.concatLists spawnGroups ++ pkgs.lib.optionals (earwigPackage != null) data.dictation;
  allRaws = builtins.concatLists rawGroups;

  indent = "      ";
  lines =
    (map (b: "${indent}${renderAction b}") allActions)
    ++ (map (b: "${indent}${renderSpawn b}") allSpawns)
    ++ (map (b: "${indent}${renderRaw b}") allRaws);
in
''
    binds {
  ${builtins.concatStringsSep "\n" lines}
    }
''
