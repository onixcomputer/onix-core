# r[impl onix.aspen3.sketch_swarm.launcher] r[impl onix.aspen3.sketch_swarm.workflow]
# Sketch to Swarm: draw (and say) a change on the tablet, get a staged Cairn
# change and an onix-deck Decision Card to approve with one tap.
#
#   sketch-capture     screen region (grim + slurp), image/PDF/Xournal++/Rnote
#                      file, newest Rnote export or clipboard image, plus an
#                      optional pw-record + Earwig voice intent
#   sketch-compile     vision model (or --dry-run template) -> Cairn change,
#                      starter Lattice DAG, change.diff and Decision Card;
#                      `promote` is the card's approve_cmd
#   onix-sketch-swarm  the tablet entry point chaining the three stages
#
# The same stages form /etc/onix/workflows/multimodal/sketch-to-cairn.ncl.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  system = pkgs.stdenv.hostPlatform.system;
  onixWorktreeGc = inputs.kiln-fleet.packages.${system}.onix-worktree-gc;
  # aspen3 imports the Earwig module, so the option always exists here.
  earwigPackage = lib.optional config.services.earwig.enable config.services.earwig.package;

  sketchCompileScript = pkgs.writers.writePython3 "sketch-compile" {
    # Long lines carry prompt text and Nickel templates; W503 is flake8's
    # own default ignore, which an explicit ignore list would drop.
    flakeIgnore = [
      "E501"
      "W503"
    ];
  } (builtins.readFile ./sketch-to-swarm/sketch-compile.py);

  sketch-compile = pkgs.writeShellApplication {
    name = "sketch-compile";
    runtimeInputs = [
      pkgs.git
      onixWorktreeGc
    ];
    text = ''
      # Decision Cards name this wrapper in approve_cmd, so promote gets PATH.
      export ONIX_SKETCH_COMPILE_BIN="''${ONIX_SKETCH_COMPILE_BIN:-$0}"
      exec ${sketchCompileScript} "$@"
    '';
  };

  sketch-capture = pkgs.writeShellApplication {
    name = "sketch-capture";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
      pkgs.gnugrep
      pkgs.gnused
      pkgs.grim
      pkgs.imagemagick
      pkgs.jq
      pkgs.libnotify
      pkgs.pipewire
      pkgs.poppler-utils
      pkgs.rnote
      pkgs.slurp
      pkgs.wl-clipboard
      pkgs.xournalpp
    ]
    ++ earwigPackage;
    text = builtins.readFile ./sketch-to-swarm/sketch-capture.sh;
  };

  onix-sketch-swarm = pkgs.writeShellApplication {
    name = "onix-sketch-swarm";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.jq
      pkgs.libnotify
      sketch-capture
      sketch-compile
    ];
    text = ''
      if [ -z "''${ONIX_SKETCH_WORKFLOW:-}" ]; then
        if [ -r /etc/onix/workflows/multimodal/sketch-to-cairn.ncl ]; then
          export ONIX_SKETCH_WORKFLOW=/etc/onix/workflows/multimodal/sketch-to-cairn.ncl
        else
          export ONIX_SKETCH_WORKFLOW=${../../workflows/multimodal/sketch-to-cairn.ncl}
        fi
      fi
    '' + builtins.readFile ./sketch-to-swarm/onix-sketch-swarm.sh;
  };
in
{
  environment.systemPackages = [
    onix-sketch-swarm
    sketch-capture
    sketch-compile
    pkgs.grim
    pkgs.slurp
    pkgs.wl-clipboard
    pkgs.libnotify
  ];

  environment.etc."onix/workflows/multimodal/sketch-to-cairn.ncl".source =
    ../../workflows/multimodal/sketch-to-cairn.ncl;

  # A launcher entry so tablet mode needs no keyboard: tap it in the Noctalia
  # launcher, draw a region, speak; the long-press actions pick other sources.
  home-manager.users.brittonr.xdg.desktopEntries.onix-sketch-swarm = {
    name = "Sketch to Swarm";
    genericName = "Sketch to Cairn change";
    comment = "Select a sketch on screen, describe it aloud, and stage a Cairn change for onix-deck";
    icon = "draw-freehand";
    exec = "${lib.getExe onix-sketch-swarm} --region --voice";
    terminal = false;
    categories = [
      "Development"
      "Graphics"
    ];
    settings.Keywords = "sketch;draw;pen;cairn;swarm;tablet;";
    actions = {
      latest-rnote = {
        name = "Newest Rnote sketch + voice";
        exec = "${lib.getExe onix-sketch-swarm} --latest-rnote --voice";
      };
      clipboard = {
        name = "Clipboard image + voice";
        exec = "${lib.getExe onix-sketch-swarm} --clipboard --voice";
      };
      region-silent = {
        name = "Screen region, no voice";
        exec = "${lib.getExe onix-sketch-swarm} --region";
      };
      stop-voice = {
        name = "Stop voice note";
        exec = "${lib.getExe onix-sketch-swarm} --stop-voice";
      };
    };
  };
}
