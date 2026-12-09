# Hermetic 4K (3840x2160) OP-XY / Braun micro-perforated speaker grille
# wallpaper matching Pixel `rex-android` (`OpWallpaperView.java` `braun` mode).
#
# Surface specification:
# - Pure OLED black (#000000) base
# - Centered 24px-pitch circular perforations (#161616, r=2.3px; 160x90 symmetric grid)
# - Radial OLED vignette (center 50%/46%, stops 0%/56%/100% -> 0/0.15/0.80 alpha)
{
  lib,
  pkgs,
  ...
}:
let
  braunGrilleSvg = pkgs.writeText "opxy-braun-grille.svg" ''
    <svg xmlns="http://www.w3.org/2000/svg" width="3840" height="2160" viewBox="0 0 3840 2160">
      <defs>
        <pattern id="braun-grille" width="24" height="24" patternUnits="userSpaceOnUse">
          <circle cx="12" cy="12" r="2.3" fill="#161616"/>
        </pattern>
        <radialGradient
          id="oled-vignette"
          gradientUnits="userSpaceOnUse"
          cx="1920"
          cy="993.6"
          r="2312.5"
        >
          <stop offset="0%" stop-color="#000000" stop-opacity="0"/>
          <stop offset="56%" stop-color="#000000" stop-opacity="0.15"/>
          <stop offset="100%" stop-color="#000000" stop-opacity="0.80"/>
        </radialGradient>
      </defs>
      <rect width="3840" height="2160" fill="#000000"/>
      <rect width="3840" height="2160" fill="url(#braun-grille)"/>
      <rect width="3840" height="2160" fill="url(#oled-vignette)"/>
    </svg>
  '';

  opxyBraunGrillePng =
    pkgs.runCommand "opxy-braun-grille.png"
      {
        nativeBuildInputs = [ pkgs.librsvg ];
      }
      ''
        rsvg-convert \
          --width=3840 \
          --height=2160 \
          --format=png \
          --output="$out" \
          ${braunGrilleSvg}
      '';
in
{
  options.onix.opxy.braunWallpaper = lib.mkOption {
    type = lib.types.path;
    readOnly = true;
    default = opxyBraunGrillePng;
    description = "Store path of the generated 4K OP-XY Braun micro-perforated grille PNG wallpaper.";
  };

  config = {
    xdg.dataFile."wallpapers/opxy-braun-grille.png".source = opxyBraunGrillePng;
  };
}
