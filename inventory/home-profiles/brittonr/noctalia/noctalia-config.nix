{
  config,
  ...
}:
let
  # Import each section, passing config as parameter
  bar = import ./noctalia-sections/bar.nix config;
  general = import ./noctalia-sections/general.nix config;
  notifications = import ./noctalia-sections/notifications.nix config;
  wallpaper = import ./noctalia-sections/wallpaper.nix config;
  launcher = import ./noctalia-sections/launcher.nix config;
  session = import ./noctalia-sections/session.nix config;
  system = import ./noctalia-sections/system.nix config;
  extras = import ./noctalia-sections/extras.nix config;

in
{
  programs.noctalia = {
    enable = true;

    # Run `noctalia config validate` on the generated TOML at build time.
    # Validation fails only on errors; keys v5 no longer knows are warnings.
    # The bar and plugin tables use the v5 schema. The other sections still
    # carry v4-era keys that v5 ignores (unknown-setting warnings); migrate
    # them section by section against `noctalia config export full`.
    checkConfig = true;

    # Merge all section settings.
    settings = bar // general // notifications // wallpaper // launcher // session // system // extras;
  };

  # Force-overwrite Noctalia's runtime-writable config on each activation.
  xdg.configFile."noctalia/config.toml".force = true;
}
