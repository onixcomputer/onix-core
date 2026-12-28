{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib)
    mkIf
    ;

  # Theme NCL data from the shared lazy cache in theme-data.nix.
  # Each theme is a separate thunk — only forced when accessed.
  allThemeData = config.theme.allData;
  activeThemeData = allThemeData.${config.theme.active};

  themeNames = builtins.attrNames allThemeData;

  # Package-dependent fields per theme (can't live in NCL)
  themePackages = {
    tokyo-night = {
      gtk.theme = {
        name = "Tokyonight-Dark";
        package = pkgs.tokyonight-gtk-theme;
      };
      gtk.iconTheme = {
        name = "Papirus-Dark";
        package = pkgs.papirus-icon-theme;
      };
    };

    adwaita-dark = {
      gtk.theme = {
        name = "Adwaita-dark";
        package = pkgs.gnome-themes-extra;
      };
      gtk.iconTheme = {
        name = "Papirus-Dark";
        package = pkgs.papirus-icon-theme;
      };
    };

    adwaita-light = {
      gtk.theme = {
        name = "Adwaita";
        package = pkgs.gnome-themes-extra;
      };
      gtk.iconTheme = {
        name = "Papirus-Light";
        package = pkgs.papirus-icon-theme;
      };
    };

    everblush = {
      gtk.theme = {
        name = "Adwaita";
        package = pkgs.gnome-themes-extra;
      };
      gtk.iconTheme = {
        name = "Papirus-Light";
        package = pkgs.papirus-icon-theme;
      };
    };

    solarized-dark = {
      gtk.theme = {
        name = "NumixSolarizedDarkBlue";
        package = pkgs.numix-solarized-gtk-theme;
      };
      gtk.iconTheme = {
        name = "Papirus-Dark";
        package = pkgs.papirus-icon-theme;
      };
    };

    onix-obsidian = {
      gtk.theme = {
        name = "Adwaita-dark";
        package = pkgs.gnome-themes-extra;
      };
      gtk.iconTheme = {
        name = "Papirus-Dark";
        package = pkgs.papirus-icon-theme;
      };
    };

    catppuccin-mocha = {
      gtk.theme = {
        name = "catppuccin-mocha-mauve-standard";
        package = pkgs.catppuccin-gtk.override {
          variant = "mocha";
          accents = [ "mauve" ];
        };
      };
      gtk.iconTheme = {
        name = "Papirus-Dark";
        package = pkgs.papirus-icon-theme;
      };
    };

    gruvbox-dark = {
      gtk.theme = {
        name = "Gruvbox-Dark";
        package = pkgs.gruvbox-gtk-theme;
      };
      gtk.iconTheme = {
        name = "Papirus-Dark";
        package = pkgs.papirus-icon-theme;
      };
    };

    nord = {
      gtk.theme = {
        name = "Nordic";
        package = pkgs.nordic;
      };
      gtk.iconTheme = {
        name = "Papirus-Dark";
        package = pkgs.papirus-icon-theme;
      };
    };

    kanagawa = {
      gtk.theme = {
        name = "Adwaita-dark";
        package = pkgs.gnome-themes-extra;
      };
      gtk.iconTheme = {
        name = "Papirus-Dark";
        package = pkgs.papirus-icon-theme;
      };
    };

    rose-pine = {
      gtk.theme = {
        name = "Adwaita-dark";
        package = pkgs.gnome-themes-extra;
      };
      gtk.iconTheme = {
        name = "Papirus-Dark";
        package = pkgs.papirus-icon-theme;
      };
    };
  };

  # Merged theme: NCL data + package fields
  pkgData = themePackages.${config.theme.active} or { };
  preferDark = activeThemeData.gtk.prefer_dark_theme or true;

  # Wallpaper metadata has one source of truth; only derivations live in Nix.
  fetchedWallpapers =
    themeData:
    lib.mapAttrs (
      _: metadata:
      metadata
      // {
        source = pkgs.fetchurl { inherit (metadata) url sha256; };
      }
    ) ((themeData.wallpapers or { }).collection or { });

  mergedWallpapers = fetchedWallpapers activeThemeData;
in
{
  # Options are declared in brittonr/base/theme-data.nix (available to all profiles).
  # This module enriches theme.data with package-dependent fields for desktop.

  config = {
    # Populate theme.data with merged NCL + package data
    theme.data = activeThemeData // {
      gtk = (activeThemeData.gtk or { }) // (pkgData.gtk or { });
      wallpapers = (activeThemeData.wallpapers or { }) // {
        collection = mergedWallpapers;
      };
    };

    home = {
      # Symlink wallpapers from all themes
      file =
        let
          allWallpapers = lib.foldl' (
            acc: themeName: acc // fetchedWallpapers allThemeData.${themeName}
          ) { } themeNames;
        in
        lib.mapAttrs' (
          name: wallpaperConfig:
          lib.nameValuePair "Pictures/Wallpapers/${name}" {
            inherit (wallpaperConfig) source;
          }
        ) allWallpapers;

      activation.setThemeWallpaper = lib.hm.dag.entryAfter [ "linkGeneration" ] (
        mkIf (config.theme.autoSetMatchingWallpaper && activeThemeData ? wallpapers) ''
          STATE_FILE="''${XDG_CACHE_HOME:-$HOME/.cache}/wallpaper-state"
          mkdir -p "$(dirname "$STATE_FILE")"

          ${
            if (activeThemeData.wallpapers.main or "wl-walls") == "wl-walls" then
              # wl-walls animated wallpaper — managed by noctalia plugin autoStart.
              # Write sentinel so restore-wallpaper knows not to set a static image.
              ''
                echo "wl-walls" > "$STATE_FILE"
              ''
            else
              ''
                WALLPAPER="$HOME/Pictures/Wallpapers/${activeThemeData.wallpapers.main}"
                if [[ -e "$WALLPAPER" ]]; then
                  echo "$WALLPAPER" > "$STATE_FILE"
                  ${pkgs.systemd}/bin/systemctl --user restart apply-theme-wallpaper.service || true
                fi
              ''
          }
        ''
      );

      # Do not force GTK_THEME in sessionVariables: setting GTK_THEME overrides
      # runtime `gsettings color-scheme` / `gtk-theme` switches from onix-theme
      # and darkman. Initial defaults are provided by gtk.theme + dconf below.
    };

    systemd.user.services.apply-theme-wallpaper = mkIf config.theme.autoSetMatchingWallpaper {
      Unit = {
        Description = "Apply theme wallpaper";
        After = [ "graphical-session.target" ];
      };
      Service = {
        Type = "oneshot";
        RemainAfterExit = false;
        ExecStart = "${pkgs.bash}/bin/bash -c 'PATH=$HOME/.nix-profile/bin:$PATH restore-wallpaper'";
      };
    };

    gtk = {
      enable = true;
      gtk4.theme = null; # GTK4 apps use gtk4.extraConfig, not GTK3 theme packages
      theme =
        pkgData.gtk.theme or {
          name = "Adwaita-dark";
          package = pkgs.gnome-themes-extra;
        };
      iconTheme =
        pkgData.gtk.iconTheme or {
          name = "Papirus-Dark";
          package = pkgs.papirus-icon-theme;
        };
      gtk3.extraConfig.gtk-application-prefer-dark-theme = preferDark;
      gtk4.extraConfig.gtk-application-prefer-dark-theme = preferDark;
    };

    dconf = {
      enable = true;
      settings."org/gnome/desktop/interface" = {
        color-scheme = if preferDark then "prefer-dark" else "default";
        gtk-theme = (pkgData.gtk.theme or { }).name or "Adwaita-dark";
        icon-theme = (pkgData.gtk.iconTheme or { }).name or "Papirus-Dark";
      };
    };

    qt = {
      enable = true;
      # "gtk" loads GTK2's X11 backend (libgdk-x11-2.0.so.0) which crashes
      # quickshell/noctalia-shell on suspend/resume: the X11 connection goes
      # stale, gdk_x_io_error calls exit(), and Qt render threads SIGSEGV
      # during cleanup. "adwaita" is pure Qt — no X11, no GTK2.
      platformTheme.name = "adwaita";
      style.name = if preferDark then "adwaita-dark" else "adwaita";
    };
  };
}
