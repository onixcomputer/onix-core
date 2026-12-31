{
  lib,
  stdenv,
  rustc,
  cargo,
}:
stdenv.mkDerivation {
  pname = "onix-agent-hook";
  version = "0.1.0";

  src = lib.cleanSource ./.;

  nativeBuildInputs = [
    rustc
    cargo
  ];

  # Zero external crates: builds completely offline in Nix sandbox without a vendor tarball.
  buildPhase = ''
    runHook preBuild
    export CARGO_HOME="$TMPDIR/cargo-home"
    cargo build --release --offline
    runHook postBuild
  '';

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    export CARGO_HOME="$TMPDIR/cargo-home"
    cargo test --offline
    ./target/release/onix-agent-hook --self-test
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/bin"
    cp target/release/onix-agent-hook "$out/bin/onix-agent-hook"
    runHook postInstall
  '';

  meta = {
    description = "Zero-spawn Rust hook and Mneme/OnixResearch stack bridge for agy and omp";
    mainProgram = "onix-agent-hook";
    license = with lib.licenses; [
      mit
      asl20
    ];
    platforms = lib.platforms.unix;
  };
}
