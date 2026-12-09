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
}:
let
  prefixDeps =
    lib.optionals stdenv.hostPlatform.isLinux [
      openssh
      fuzzel
      libnotify
      xdg-utils
      wl-clipboard
    ]
    ++ lib.optionals (stdenv.hostPlatform.isDarwin && choose-gui != null) [
      choose-gui
    ];
  suffixDeps = lib.optionals stdenv.hostPlatform.isDarwin [ openssh ];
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
        ${lib.optionalString (suffixDeps != [ ]) ''--suffix PATH : "${lib.makeBinPath suffixDeps}"''}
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
