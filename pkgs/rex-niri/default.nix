{
  lib,
  rustPlatform,
  makeWrapper,
  openssh,
  fuzzel,
  libnotify,
  xdg-utils,
  wl-clipboard,
}:
rustPlatform.buildRustPackage {
  pname = "rex-niri";
  version = "0.1.0";

  src = lib.cleanSource ./.;
  cargoLock.lockFile = ./Cargo.lock;

  nativeBuildInputs = [ makeWrapper ];

  postInstall = ''
    for bin in rex-niri rex-attach; do
      wrapProgram "$out/bin/$bin" \
        --prefix PATH : "${
          lib.makeBinPath [
            openssh
            fuzzel
            libnotify
            xdg-utils
            wl-clipboard
          ]
        }"
    done
  '';

  meta = {
    description = "Pure-Rust, terminal-emulator-agnostic Rex client and Niri/Noctalia bridge";
    mainProgram = "rex-niri";
    license = with lib.licenses; [
      mit
      asl20
    ];
    platforms = lib.platforms.linux;
  };
}
