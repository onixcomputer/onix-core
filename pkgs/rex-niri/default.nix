{
  lib,
  stdenv,
  rustPlatform,
  makeWrapper,
  git,
  openssh,
  fuzzel,
  libnotify,
  xdg-utils,
  wl-clipboard,
  choose-gui ? null,
  defaultTerminal ? null,
  extraSuffixDeps ? [ ],
  headless ? false,
}:
let
  prefixDeps =
    lib.optionals stdenv.hostPlatform.isLinux (
      [ openssh ]
      ++ lib.optionals (!headless) [
        fuzzel
        libnotify
        xdg-utils
        wl-clipboard
      ]
    )
    ++ lib.optionals (stdenv.hostPlatform.isDarwin && !headless && choose-gui != null) [
      choose-gui
    ];
  suffixDeps = lib.optionals stdenv.hostPlatform.isDarwin [ openssh ] ++ extraSuffixDeps;
in
rustPlatform.buildRustPackage {
  pname = "rex-niri";
  version = "0.1.0";

  src = lib.cleanSource ./.;
  cargoLock.lockFile = ./Cargo.lock;

  nativeBuildInputs = [ makeWrapper ];
  nativeCheckInputs = [ git ];

  postInstall = ''
    for bin in rex-niri rex-attach; do
      wrapProgram "$out/bin/$bin" \
        --prefix PATH : "${lib.makeBinPath prefixDeps}" \
        ${lib.optionalString (suffixDeps != [ ]) ''--suffix PATH : "${lib.makeBinPath suffixDeps}"''} \
        --set-default ONIX_MESH_CONFIG "/etc/aspen-fabric/onix-mesh.json" \
        --set-default ONIX_MESH_CONTINUITY_MODE "dataspace" \
        --set-default ONIX_MESH_DATASPACE_PORT "onix.mesh.continuity.dataspace.v1" \
        ${
          lib.optionalString (
            defaultTerminal != null
          ) ''--set-default REX_NIRI_TERMINAL ${lib.escapeShellArg defaultTerminal}''
        }
    done
  '';

  meta = {
    description = "Pure-Rust, terminal-emulator-agnostic Rex client and Niri/Noctalia bridge";
    mainProgram = "rex-niri";
    license = with lib.licenses; [
      mit
      asl20
    ];
    platforms = lib.platforms.unix;
  };
}
