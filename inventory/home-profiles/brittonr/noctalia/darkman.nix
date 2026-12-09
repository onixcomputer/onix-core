{ pkgs, config, ... }:
let
  onixTheme = "${config.onix.theme.package}/bin/onix-theme";
in
{
  # Darkman service for automatic light/dark mode switching based on sunrise/sunset
  services.darkman = {
    enable = true;

    settings = {
      inherit (config.location) lat lng;
    };

    # Scripts to run when switching to dark mode
    darkModeScripts = {
      gtk-theme = ''
        ${pkgs.dconf}/bin/dconf write /org/gnome/desktop/interface/color-scheme "'prefer-dark'"
      '';
      onix-theme = ''
        ${onixTheme} apply --pack op-xy --source darkman || true
      '';
    };

    # Scripts to run when switching to light mode
    lightModeScripts = {
      gtk-theme = ''
        ${pkgs.dconf}/bin/dconf write /org/gnome/desktop/interface/color-scheme "'prefer-light'"
      '';
      onix-theme = ''
        ${onixTheme} apply --pack op-1-field --source darkman || true
      '';
    };
  };

  # Configure xdg-desktop-portal to use darkman for settings
  xdg.portal.config.common."org.freedesktop.impl.portal.Settings" = [ "darkman" ];
}
