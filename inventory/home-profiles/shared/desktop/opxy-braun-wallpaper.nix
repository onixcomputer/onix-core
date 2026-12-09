# Hermetic 4K (3840x2160) procedural hardware wallpapers matching Pixel
# `rex-android` (`OpWallpaperView.java`).
#
# Preserves the exact byte-compatible OP-XY / Braun micro-perforated speaker
# grille wallpaper (`opxy-braun-grille.png`) while exposing a reusable
# `options.onix.opxy.mkProceduralWallpaper` builder for all 4 design-token
# surface patterns:
#   - `braun-grille`    (OP-XY: pure OLED #000000 + 24px #161616 perforations)
#   - `etched-grid`     (OP-1 Field: machined hairline anodized aluminum grid)
#   - `micro-grid`      (Braun TP1 / Kanagawa / Tokyo Night: 32px/160px micro-dot matrix)
#   - `paper-fiducials` (E-Ink Focus: architectural dot-grid + corner crop fiducials)
{
  lib,
  pkgs,
  ...
}:
let
  # Exact byte-compatible OP-XY Braun micro-perforated speaker grille SVG.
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

  mkProceduralWallpaper =
    pack:
    let
      wp = pack.wallpaper or pack;
      packId = pack.id or wp.pattern;
      pattern = wp.pattern;
      baseColor = wp.baseColor;
      dotColor = wp.dotColor;
      dotAlpha = wp.dotAlpha;
      accentColor = wp.accentColor;
      vignetteOpacity = wp.vignetteOpacity;
      shadowColor = (pack.surface or { }).shadow or "#000000";

      isCanonicalBraunGrille =
        pattern == "braun-grille"
        && baseColor == "#000000"
        && dotColor == "#161616"
        && dotAlpha == 1.0
        && vignetteOpacity == 0.80;

      svgContent =
        if pattern == "braun-grille" then
          ''
            <svg xmlns="http://www.w3.org/2000/svg" width="3840" height="2160" viewBox="0 0 3840 2160">
              <defs>
                <pattern id="braun-grille" width="24" height="24" patternUnits="userSpaceOnUse">
                  <circle cx="12" cy="12" r="2.3" fill="${dotColor}" fill-opacity="${toString dotAlpha}"/>
                </pattern>
                <radialGradient
                  id="oled-vignette"
                  gradientUnits="userSpaceOnUse"
                  cx="1920"
                  cy="993.6"
                  r="2312.5"
                >
                  <stop offset="0%" stop-color="${baseColor}" stop-opacity="0"/>
                  <stop offset="56%" stop-color="${baseColor}" stop-opacity="${toString (vignetteOpacity * 0.1875)}"/>
                  <stop offset="100%" stop-color="${baseColor}" stop-opacity="${toString vignetteOpacity}"/>
                </radialGradient>
              </defs>
              <rect width="3840" height="2160" fill="${baseColor}"/>
              <rect width="3840" height="2160" fill="url(#braun-grille)"/>
              <rect width="3840" height="2160" fill="url(#oled-vignette)"/>
            </svg>
          ''
        else if pattern == "etched-grid" then
          ''
            <svg xmlns="http://www.w3.org/2000/svg" width="3840" height="2160" viewBox="0 0 3840 2160">
              <defs>
                <pattern id="etched-minor" width="48" height="48" patternUnits="userSpaceOnUse">
                  <path d="M 48 0 L 0 0 0 48" fill="none" stroke="${dotColor}" stroke-width="1" stroke-opacity="${toString (dotAlpha * 0.45)}"/>
                </pattern>
                <pattern id="etched-major" width="192" height="192" patternUnits="userSpaceOnUse">
                  <path d="M 192 0 L 0 0 0 192" fill="none" stroke="${dotColor}" stroke-width="1.25" stroke-opacity="${toString dotAlpha}"/>
                  <path d="M -5 0 L 5 0 M 0 -5 L 0 5" fill="none" stroke="${dotColor}" stroke-width="1.5" stroke-opacity="${toString dotAlpha}"/>
                </pattern>
                <radialGradient
                  id="etched-vignette"
                  gradientUnits="userSpaceOnUse"
                  cx="1920"
                  cy="1080"
                  r="2380"
                >
                  <stop offset="0%" stop-color="${shadowColor}" stop-opacity="0"/>
                  <stop offset="68%" stop-color="${shadowColor}" stop-opacity="${toString (vignetteOpacity * 0.25)}"/>
                  <stop offset="100%" stop-color="${shadowColor}" stop-opacity="${toString vignetteOpacity}"/>
                </radialGradient>
              </defs>
              <rect width="3840" height="2160" fill="${baseColor}"/>
              <rect width="3840" height="2160" fill="url(#etched-minor)"/>
              <rect width="3840" height="2160" fill="url(#etched-major)"/>
              <g fill="none" stroke="${accentColor}" stroke-width="1.5" stroke-opacity="0.28">
                <path d="M 96 124 L 96 96 L 124 96"/>
                <path d="M 3744 124 L 3744 96 L 3716 96"/>
                <path d="M 96 2036 L 96 2064 L 124 2064"/>
                <path d="M 3744 2036 L 3744 2064 L 3716 2064"/>
              </g>
              <rect width="3840" height="2160" fill="url(#etched-vignette)"/>
            </svg>
          ''
        else if pattern == "micro-grid" then
          ''
            <svg xmlns="http://www.w3.org/2000/svg" width="3840" height="2160" viewBox="0 0 3840 2160">
              <defs>
                <pattern id="micro-dots" width="32" height="32" patternUnits="userSpaceOnUse">
                  <circle cx="16" cy="16" r="1.5" fill="${dotColor}" fill-opacity="${toString dotAlpha}"/>
                </pattern>
                <pattern id="major-dots" width="160" height="160" patternUnits="userSpaceOnUse">
                  <circle cx="16" cy="16" r="2.2" fill="${dotColor}" fill-opacity="${toString dotAlpha}"/>
                </pattern>
                <radialGradient
                  id="micro-vignette"
                  gradientUnits="userSpaceOnUse"
                  cx="1920"
                  cy="993.6"
                  r="2312.5"
                >
                  <stop offset="0%" stop-color="${shadowColor}" stop-opacity="0"/>
                  <stop offset="58%" stop-color="${shadowColor}" stop-opacity="${toString (vignetteOpacity * 0.25)}"/>
                  <stop offset="100%" stop-color="${shadowColor}" stop-opacity="${toString vignetteOpacity}"/>
                </radialGradient>
              </defs>
              <rect width="3840" height="2160" fill="${baseColor}"/>
              <rect width="3840" height="2160" fill="url(#micro-dots)"/>
              <rect width="3840" height="2160" fill="url(#major-dots)"/>
              <rect width="3840" height="2160" fill="url(#micro-vignette)"/>
            </svg>
          ''
        else if pattern == "paper-fiducials" then
          ''
            <svg xmlns="http://www.w3.org/2000/svg" width="3840" height="2160" viewBox="0 0 3840 2160">
              <defs>
                <pattern id="paper-dots" width="64" height="64" patternUnits="userSpaceOnUse">
                  <circle cx="32" cy="32" r="1.15" fill="${dotColor}" fill-opacity="${toString dotAlpha}"/>
                </pattern>
                <radialGradient
                  id="paper-vignette"
                  gradientUnits="userSpaceOnUse"
                  cx="1920"
                  cy="1080"
                  r="2420"
                >
                  <stop offset="0%" stop-color="${shadowColor}" stop-opacity="0"/>
                  <stop offset="72%" stop-color="${shadowColor}" stop-opacity="${toString (vignetteOpacity * 0.25)}"/>
                  <stop offset="100%" stop-color="${shadowColor}" stop-opacity="${toString vignetteOpacity}"/>
                </radialGradient>
              </defs>
              <rect width="3840" height="2160" fill="${baseColor}"/>
              <rect width="3840" height="2160" fill="url(#paper-dots)"/>
              <g fill="none" stroke="${accentColor}" stroke-width="1.5" stroke-opacity="0.22">
                <path d="M 96 128 L 96 96 L 128 96"/>
                <path d="M 3744 128 L 3744 96 L 3712 96"/>
                <path d="M 96 2032 L 96 2064 L 128 2064"/>
                <path d="M 3744 2032 L 3744 2064 L 3712 2064"/>
                <path d="M 1906 96 L 1934 96 M 1920 82 L 1920 110"/>
                <path d="M 1906 2064 L 1934 2064 M 1920 2050 L 1920 2078"/>
              </g>
              <rect width="3840" height="2160" fill="url(#paper-vignette)"/>
            </svg>
          ''
        else
          throw "mkProceduralWallpaper: unknown wallpaper pattern '${pattern}' for pack '${packId}'";

      svgFile = pkgs.writeText "onix-wallpaper-${packId}.svg" svgContent;
    in
    if isCanonicalBraunGrille then
      opxyBraunGrillePng
    else
      pkgs.runCommand "onix-wallpaper-${packId}.png"
        {
          nativeBuildInputs = [ pkgs.librsvg ];
        }
        ''
          rsvg-convert \
            --width=3840 \
            --height=2160 \
            --format=png \
            --output="$out" \
            ${svgFile}
        '';
in
{
  options.onix.opxy = {
    braunWallpaper = lib.mkOption {
      type = lib.types.path;
      readOnly = true;
      default = opxyBraunGrillePng;
      description = "Store path of the generated 4K OP-XY Braun micro-perforated grille PNG wallpaper.";
    };

    mkProceduralWallpaper = lib.mkOption {
      type = lib.types.functionTo lib.types.path;
      readOnly = true;
      default = mkProceduralWallpaper;
      description = "Build a 4K (3840x2160) procedural hardware PNG wallpaper derivation for a design-token pack.";
    };
  };

  config = {
    xdg.dataFile."wallpapers/opxy-braun-grille.png".source = opxyBraunGrillePng;
  };
}
