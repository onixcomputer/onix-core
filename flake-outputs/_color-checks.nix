# Check for stale config.colors references in home-profiles.
#
# After the NCL color unification, all modules should use config.theme
# instead of config.colors. This check catches forgotten references.
{ self, pkgs, ... }:
{
  checks.no-stale-color-refs = pkgs.runCommand "no-stale-color-refs" { } ''
    stale=$(
      ${pkgs.ripgrep}/bin/rg -l \
        'config\.colors\b' \
        ${self + "/inventory/home-profiles"} \
        --glob '*.nix' \
        --glob '!*color-scheme.nix' \
        || true
    )
    if [ -n "$stale" ]; then
      echo "ERROR: Found stale config.colors references (use config.theme instead):"
      echo "$stale"
      exit 1
    fi
    echo "No stale config.colors references found"
    touch $out
  '';

  checks.theme-input-contract =
    pkgs.runCommand "theme-input-contract"
      {
        nativeBuildInputs = [
          pkgs.nickel
          pkgs.jq
        ];
      }
      ''
        themes=${../inventory/home-profiles/shared/desktop/themes}
        nickel export --format json "$themes/fixture-valid-overrides.ncl" > "$TMPDIR/valid.json"
        jq -e '
          .accent.hex == "#123456" and .accent_rgb == "18, 52, 86" and
          .accent2_rgb == "171, 205, 239" and .bg_dark_rgb == "5, 6, 7" and
          .opacity.terminal == "0.75" and .opacity.popups == "0.90" and
          .waybar_style.module_radius == "0" and
          .editor.black.hex == "#123456" and
          .gtk.prefer_dark_theme == false and
          .wallpapers.collection["fixture.png"].url == "https://example.org/fixture.png" and
          .wallpapers.collection["fixture.png"].sha256 == "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
        ' "$TMPDIR/valid.json" >/dev/null

        for fixture in typo opacity waybar gtk wallpapers editor; do
          if nickel export --format json "$themes/fixture-invalid-$fixture.ncl" > /dev/null 2> "$TMPDIR/invalid.log"; then
            echo "ERROR: invalid theme override accepted: $fixture" >&2
            exit 1
          fi
        done
        touch "$out"
      '';
}
