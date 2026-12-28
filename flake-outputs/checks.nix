# Flake checks: machine builds, vars/secrets validation, packages, devShells, VM tests.
#
# Composes _machine-checks.nix, _vars-checks.nix, and
# _vm-tests.nix, then adds package-* and devShell-* checks
# so buildbot verifies everything.
{
  self,
  self',
  inputs',
  lib,
  system,
  ...
}:
let
  # Harnesses evaluate modules outside a machine, so give them the same
  # onixpkgs packages that shared-nix.nix overlays onto every machine.
  pkgs = import self.inputs.nixpkgs {
    inherit system;
    overlays = [ self.inputs.onixpkgs.overlays.default ];
    config = { };
  };
  innerArgs = {
    inherit
      self
      self'
      inputs'
      pkgs
      lib
      system
      ;
  };
  machineChecks = (import ./_machine-checks.nix) innerArgs;
  sshHostKeyChecks = (import ./_ssh-host-key-checks.nix) innerArgs;
  varsChecks = (import ./_vars-checks.nix) innerArgs;
  vmTests = (import ./_vm-tests.nix) { inherit pkgs lib; };
  wasmChecks = (import ./_wasm-checks.nix) innerArgs;
  tagChecks = (import ./_tag-checks.nix) innerArgs;
  moduleChecks = (import ./_module-checks.nix) innerArgs;
  nickelChecks = (import ./_nickel-checks.nix) innerArgs;
  nickelHomeChecks = (import ./_nickel-home-checks.nix) innerArgs;
  nickelInventoryChecks = (import ./_nickel-inventory-checks.nix) innerArgs;
  builderChecks = (import ./_builder-checks.nix) innerArgs;
  colorChecks = (import ./_color-checks.nix) { inherit self pkgs; };
  grafanaChecks = (import ./_grafana-checks.nix) innerArgs;
  helixChecks = (import ./_helix-checks.nix) innerArgs;
  homeManagerChecks = (import ./_home-manager-checks.nix) innerArgs;
  kacheNixRustChecks = (import ./_kache-nix-rust-checks.nix) innerArgs;
  llmAgentsChecks = (import ./_llm-agents-checks.nix) innerArgs;
  meshLlmChecks = (import ./_mesh-llm-checks.nix) innerArgs;
  dgxSparkPowerChecks = (import ./_dgx-spark-power-checks.nix) innerArgs;
  dgxDevenvChecks = (import ./_dgx-devenv-checks.nix) innerArgs;
  sparkNativeChecks = (import ./_spark-native-checks.nix) innerArgs;
  personalRadicleNodeChecks = (import ./_personal-radicle-node-checks.nix) innerArgs;
  radicleCiRunnerChecks = (import ./_radicle-ci-runner-checks.nix) innerArgs;
  radicleCanonicalArtifactAdmissionChecks = (import ./_radicle-canonical-artifact-admission-checks.nix) innerArgs;
  radicleChoregraphAdmissionChecks = (import ./_radicle-choregraph-admission-checks.nix) innerArgs;
  radicleDurableFilePublicationAdmissionChecks = (import ./_radicle-durable-file-publication-admission-checks.nix) innerArgs;
  radicleExecutionGraphAdmissionChecks = (import ./_radicle-execution-graph-admission-checks.nix) innerArgs;
  radicleNodeChecks = (import ./_radicle-node-checks.nix) innerArgs;
  radiclePrivatePilotChecks = (import ./_radicle-private-pilot-checks.nix) innerArgs;
  radicleSeedReplicaChecks = (import ./_radicle-seed-replica-checks.nix) innerArgs;
  radicleSourceAdmissionChecks = (import ./_radicle-source-admission-checks.nix) innerArgs;
  seaglassKilnCiChecks = (import ./_seaglass-kiln-ci-checks.nix) innerArgs;
  desktopTailnetProxyChecks = (import ./_desktop-tailnet-proxy-checks.nix) innerArgs;
  kilnAspenCanaryChecks = (import ./_kiln-aspen-canary-checks.nix) innerArgs;
  kilnAspenRadicleCiChecks = (import ./_kiln-aspen-radicle-ci-checks.nix) innerArgs;
  kilnImplementationChecks = (import ./_kiln-implementation-checks.nix) innerArgs;
  multiverseChecks = (import ./_multiverse-checks.nix) innerArgs;
  searxngChecks = (import ./_searxng-checks.nix) innerArgs;
  driftRustfsChecks = (import ./_drift-rustfs-checks.nix) innerArgs;
  onixosChecks = (import ./_onixos-checks.nix) innerArgs;
  airplayChecks = (import ./_airplay-checks.nix) innerArgs;
  desktopOpxyChecks = (import ./_desktop-opxy-checks.nix) innerArgs;
  onixNiriCockpitChecks = (import ./_onix-niri-cockpit-checks.nix) innerArgs;

  packageChecks = lib.mapAttrs' (n: lib.nameValuePair "package-${n}") self'.packages;
  devShellChecks = lib.mapAttrs' (n: lib.nameValuePair "devShell-${n}") self'.devShells;
in
{
  checks =
    (machineChecks.checks or { })
    // (sshHostKeyChecks.checks or { })
    // (varsChecks.checks or { })
    // (vmTests.checks or { })
    // (wasmChecks.checks or { })
    // (tagChecks.checks or { })
    // (moduleChecks.checks or { })
    // nickelChecks.checks
    // nickelHomeChecks.checks
    // nickelInventoryChecks.checks
    // builderChecks
    // colorChecks.checks
    // (grafanaChecks.checks or { })
    // (helixChecks.checks or { })
    // (homeManagerChecks.checks or { })
    // driftRustfsChecks.checks
    // (kacheNixRustChecks.checks or { })
    // (llmAgentsChecks.checks or { })
    // (meshLlmChecks.checks or { })
    // (dgxSparkPowerChecks.checks or { })
    // (dgxDevenvChecks.checks or { })
    // sparkNativeChecks.checks
    // (personalRadicleNodeChecks.checks or { })
    // (radicleCiRunnerChecks.checks or { })
    // (radicleCanonicalArtifactAdmissionChecks.checks or { })
    // (radicleChoregraphAdmissionChecks.checks or { })
    // (radicleDurableFilePublicationAdmissionChecks.checks or { })
    // (radicleExecutionGraphAdmissionChecks.checks or { })
    // (radicleNodeChecks.checks or { })
    // (radiclePrivatePilotChecks.checks or { })
    // (radicleSeedReplicaChecks.checks or { })
    // (radicleSourceAdmissionChecks.checks or { })
    // (seaglassKilnCiChecks.checks or { })
    // (desktopTailnetProxyChecks.checks or { })
    // (kilnAspenCanaryChecks.checks or { })
    // (kilnAspenRadicleCiChecks.checks or { })
    // (kilnImplementationChecks.checks or { })
    // (multiverseChecks.checks or { })
    // (searxngChecks.checks or { })
    // onixosChecks.checks
    // (airplayChecks.checks or { })
    // (desktopOpxyChecks.checks or { })
    // (onixNiriCockpitChecks.checks or { })
    // packageChecks
    // devShellChecks;
}
