{ pkgs, ... }:
{
  checks.udev-rule-fragments =
    pkgs.runCommand "udev-rule-fragments"
      {
        nativeBuildInputs = [
          pkgs.nickel
          pkgs.jq
        ];
      }
      ''
        nickel export --format json ${../inventory/tags/udev-rules.ncl} > "$TMPDIR/production.json"
        jq -e '(.devices | any(.match_attr? == "*CMSIS-DAP*")) and
          (.devices | any(.subsystem? == "usb"))' "$TMPDIR/production.json" > /dev/null

        nickel export --format json ${../inventory/tags}/fixtures/valid-udev-rule-fragments.ncl > "$TMPDIR/valid.json"
        jq -e '(.devices | any(.match_attr? == "*CMSIS-DAP? [v2]*")) and
          (.devices | any(.subsystem? == "usb-serial"))' "$TMPDIR/valid.json" > /dev/null

        for fixture in ${../inventory/tags}/fixtures/invalid-udev-*.ncl; do
          if nickel export "$fixture" > /dev/null 2> "$TMPDIR/invalid.log"; then
            echo "expected Nickel udev fixture to fail: $fixture" >&2
            exit 1
          fi
        done
        touch "$out"
      '';
}
