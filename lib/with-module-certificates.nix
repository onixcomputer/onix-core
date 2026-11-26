# External modules installed outside Kbuild may lack the kmodigest certificate
# required by nixpkgs' kernel-module aggregator. Certify after stripping.
{ pkgs }:
package:
package.overrideAttrs (old: {
  nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ pkgs.buildPackages.kmodigest ];
  postFixup = (old.postFixup or "") + ''
    find "$out/lib/modules" -name '*.ko' -print0 | while IFS= read -r -d "" module; do
      test -e "$module.cer" || kmodigest "$module"
    done
  '';
})
