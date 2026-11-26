{ inputs, lib, pkgs, ... }:
{
  imports = [ inputs.bootvine.nixosModules.default ];

  services.bootvine.enable = lib.mkDefault true;

  # TUI-based greeter with tuigreet
  # Session command is configured per-machine in homeManagerOptions or machine config
  services.greetd = {
    enable = lib.mkDefault true;
    settings = {
      default_session = {
        # Default to Hyprland, override per-machine for niri-session etc
        command = lib.mkDefault "${pkgs.tuigreet}/bin/tuigreet --time --cmd Hyprland";
        user = "greeter";
      };
    };
  };

  # Bootvine owns tty12 during boot and shutdown, then yields to greetd.
  # Keep early kernel errors visible; Bootvine silences output while drawing.
  boot = {
    consoleLogLevel = lib.mkDefault 3;
    kernelParams = lib.mkDefault [
      "quiet"
      "rd.udev.log_level=3"
      "udev.log_priority=3"
    ];
  };

  # Common PAM services for desktop login
  security.pam.services = {
    login.enableGnomeKeyring = lib.mkDefault true;
    greetd.enableGnomeKeyring = lib.mkDefault true;
    hyprlock = { };
  };

  # Gnome keyring for SSH agent and secrets
  services.gnome.gnome-keyring.enable = lib.mkDefault true;
}
