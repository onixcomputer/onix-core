# Onix Unified Theme Switcher — compiled design-token pack installation,
# live hot-reload CLI (`onix-theme`), and initial XDG seeding.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  dt = config.onix.designTokens;
  packNames = dt.packNames;
  defaultPack = dt.defaultPack;
  defaultBundle = dt.bundles.${defaultPack};

  # Store-backed bundle directory used as a fallback by `onix-theme` when
  # running before Home Manager activation (e.g. isolated-HOME tests).
  themesStoreDir = pkgs.runCommand "onix-themes-store" { } ''
    mkdir -p "$out"
    ${lib.concatMapStringsSep "\n" (pack: ''
      ln -s ${dt.bundles.${pack}} "$out/${pack}"
    '') packNames}
    ln -s ${dt.catalogJson} "$out/catalog.json"
  '';

  niriPkg =
    if (inputs ? niri) && (inputs.niri.packages ? ${pkgs.stdenv.hostPlatform.system}) then
      inputs.niri.packages.${pkgs.stdenv.hostPlatform.system}.niri
    else
      null;
  noctaliaPkg = config.programs.noctalia.package or null;

  runtimePath = lib.makeBinPath (
    [
      pkgs.coreutils
      pkgs.curl
      pkgs.dconf
      pkgs.fuzzel
      pkgs.glib
      pkgs.libnotify
      pkgs.procps
    ]
    ++ lib.optional (niriPkg != null) niriPkg
    ++ lib.optional (noctaliaPkg != null) noctaliaPkg
  );

  onixTheme = pkgs.writers.writeNuBin "onix-theme" {
    makeWrapperArgs = [
      "--set-default"
      "ONIX_THEMES_STORE_DIR"
      "${themesStoreDir}"
      "--suffix"
      "PATH"
      ":"
      runtimePath
      "--suffix"
      "XDG_DATA_DIRS"
      ":"
      (pkgs.glib.getSchemaDataDirPath pkgs.gsettings-desktop-schemas)
    ];
  } ./onix-theme/onix-theme.nu;

  packDataFiles = lib.listToAttrs (
    lib.concatMap (pack: [
      (lib.nameValuePair "onix-themes/${pack}" {
        source = dt.bundles.${pack};
      })
      (lib.nameValuePair "wallpapers/onix-${pack}.png" {
        source = "${dt.bundles.${pack}}/wallpaper.png";
      })
    ]) packNames
  );

  noctaliaPaletteFiles = lib.listToAttrs (
    map (
      pack:
      lib.nameValuePair "noctalia/palettes/${pack}.json" {
        source = "${dt.bundles.${pack}}/noctalia-palette.json";
      }
    ) packNames
  );
in
{
  options.onix.theme = {
    package = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      internal = true;
      default = onixTheme;
      description = "The `onix-theme` live theme, density, and shader switcher CLI.";
    };

    themesStoreDir = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      internal = true;
      default = themesStoreDir;
      description = "Store directory containing all compiled Onix theme pack bundles and catalog.json.";
    };
  };

  config = {
    home.packages = [ onixTheme ];

    xdg.dataFile = packDataFiles // {
      "onix-themes/catalog.json".source = dt.catalogJson;
    };

    xdg.configFile = noctaliaPaletteFiles;

    home.activation.seedOnixTheme = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      cfg_home="''${XDG_CONFIG_HOME:-$HOME/.config}"
      data_home="''${XDG_DATA_HOME:-$HOME/.local/share}"

      mkdir -p \
        "$cfg_home/onix-theme" \
        "$cfg_home/niri" \
        "$cfg_home/fuzzel" \
        "$cfg_home/helix/themes" \
        "$cfg_home/rio/themes" \
        "$cfg_home/btop/themes"

      if [ ! -e "$cfg_home/onix-theme/current" ] && [ ! -L "$cfg_home/onix-theme/current" ]; then
        ln -s "$data_home/onix-themes/${defaultPack}" "$cfg_home/onix-theme/current"
      fi

      if [ ! -f "$cfg_home/niri/onix-theme.kdl" ]; then
        install -m 644 ${defaultBundle}/niri-theme.kdl "$cfg_home/niri/onix-theme.kdl"
      fi

      if [ ! -e "$cfg_home/fuzzel/fuzzel.ini" ] && [ ! -L "$cfg_home/fuzzel/fuzzel.ini" ]; then
        ln -s "$cfg_home/onix-theme/current/fuzzel.ini" "$cfg_home/fuzzel/fuzzel.ini"
      fi

      if [ ! -f "$cfg_home/helix/themes/onix-current.toml" ]; then
        install -m 644 ${defaultBundle}/helix.toml "$cfg_home/helix/themes/onix-current.toml"
      fi

      if [ ! -f "$cfg_home/rio/themes/current.toml" ]; then
        install -m 644 ${defaultBundle}/rio-theme.toml "$cfg_home/rio/themes/current.toml"
      fi

      if [ ! -e "$cfg_home/btop/themes/onix-current.theme" ] && [ ! -L "$cfg_home/btop/themes/onix-current.theme" ]; then
        ln -s "$cfg_home/onix-theme/current/btop.theme" "$cfg_home/btop/themes/onix-current.theme"
      fi
    '';
  };
}
