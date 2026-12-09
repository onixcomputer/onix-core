# Focused Home Manager and workstation input checks.
{
  self,
  pkgs,
  lib,
  system,
  ...
}:
let
  targetHomeStateVersion = "26.05";
  legacyHomeStateVersion = "25.11";

  desktopConfig = self.nixosConfigurations.britton-desktop.config;
  desktopHome = desktopConfig.home-manager.users.brittonr;
  aspen3Config = self.nixosConfigurations.aspen3.config;
  aspen3Home = aspen3Config.home-manager.users.brittonr;
  aspen1Config = self.nixosConfigurations.aspen1.config;
  aspen1Home = aspen1Config.home-manager.users.brittonr;
  actualHomeStateVersion = desktopHome.home.stateVersion;
  actualSystemStateVersion = desktopConfig.system.stateVersion;
  neovimConfig = desktopHome.programs.neovim;
  cargoConfigSource = desktopHome.home.file.".cargo/config.toml".source;
  aspen1CargoConfigSource = aspen1Home.home.file.".cargo/config.toml".source;
  aspen3CargoConfigSource = aspen3Home.home.file.".cargo/config.toml".source;
  minimumPueueHerdrVersion = "0.7.5";
  pueuePopupActionId = "dev.herdr.pueue.open-dashboard";
  pueueSplitActionId = "dev.herdr.pueue.open-dashboard-split";
  pueuePopupKey = "prefix+p";
  pueueSplitKey = "prefix+shift+p";
  invalidPueueActionId = "dev.herdr.pueue.invalid";
  pueuePluginLinkSource = "/home/brittonr/git/herdr-plugin-pueue";
  pueueStatusToken = "$pueue_status";
  pueueFirstRunningToken = "$pueue_running_1";
  pueueSecondRunningToken = "$pueue_running_2";
  unsafePueueEnvironmentToken = "$pueue_env";
  workflowPluginSources = [
    {
      source = "smarzban/herdr-file-viewer";
      revision = "96fcc0a2bdd2727ec88c38f8c8806f97b7ca0ea0";
    }
    {
      source = "persiyanov/herdr-reviewr";
      revision = "1068100ec5553f51f7527f60fb08055d7f2fd29e";
    }
    {
      source = "paulbkim-dev/vim-herdr-navigation";
      revision = "548607d0e417fdb30966846fce7436aa05a6738d";
    }
    {
      source = "osolmaz/ghzinga/plugins/herdr";
      revision = "30cf4ac79c69140cdac1c8bcf7caa54be34f361b";
    }
    {
      source = "nikok6/herdr-mirror";
      revision = "8bfc7cfca617ab92b068f8ef21b48c3bed807918";
    }
    {
      source = "NathanFlurry/herdr-plugin-jj-workspace";
      revision = "a9f1d3bcdaa2354e336a5173da85cbe4970c0f2e";
    }
    {
      source = "../herdr-plugin-pueue";
      revision = "29b2ba060297ec15909e06ef1311200c17965cbe";
    }
    {
      source = "umakers/collie-herdr";
      revision = "b2d2803b3f691e9abca74f3f15bbc37307a2026e";
    }
  ];
  workflowPluginBindings = [
    {
      action = "herdr-file-viewer.open-file-viewer";
      key = "prefix+f";
    }
    {
      action = "herdr-file-viewer.open-file-viewer-tab";
      key = "prefix+shift+f";
    }
    {
      action = "persiyanov.reviewr.toggle";
      key = "prefix+shift+e";
    }
    {
      action = "vim-herdr-navigation.left";
      key = "ctrl+h";
    }
    {
      action = "vim-herdr-navigation.down";
      key = "ctrl+j";
    }
    {
      action = "vim-herdr-navigation.up";
      key = "ctrl+k";
    }
    {
      action = "vim-herdr-navigation.right";
      key = "ctrl+l";
    }
  ];
  expectedGhzingaVersion = "0.5.0";
  invalidWorkflowPluginAction = "invalid.workflow-plugin.action";
  cairnPackageName = "cairn";
  invalidCairnPackageName = "cairn-bogus";
  octetPackageName = "cargo-octet";
  invalidOctetPackageName = "cargo-octet-bogus";
  devenvPackageName = "devenv";
  invalidDevenvPackageName = "devenv-bogus";
  secretSpecPackageName = "secretspec";
  invalidSecretSpecPackageName = "secretspec-bogus";
  kliPackageName = "kli";
  invalidKliPackageName = "kli-bogus";
  libreWolfPackageName = "librewolf";
  herdrAppPackageName = "herdr-app";
  invalidHerdrAppPackageName = "herdr-app-bogus";
  packageName = package: package.pname or (lib.getName package);
  packagePriority = package: package.meta.priority or lib.meta.defaultPriority;
  findHomePackageNamed =
    expectedName: home:
    lib.findFirst (package: packageName package == expectedName) null home.home.packages;
  usesUploadedCairnArtifactInput =
    package: packageName package == cairnPackageName && (package.usesUploadedArtifactInput or false);
  hasHomePackageNamed = expectedName: home: findHomePackageNamed expectedName home != null;

  brittonrDevHomes = {
    desktop = desktopHome;
    laptop = aspen3Home;
    server = aspen1Home;
  };
  homePackages = desktopHome.home.packages;
  aspen3LibreWolfPackage = findHomePackageNamed libreWolfPackageName aspen3Home;
  aspen3LibreWolfExecutable =
    if aspen3LibreWolfPackage == null then
      "/missing-librewolf/bin/librewolf"
    else
      "${aspen3LibreWolfPackage}/bin/librewolf";
  ghzingaPackage = lib.findFirst (package: (package.pname or null) == "ghzinga") null homePackages;
  ghzingaPackageVersion = if ghzingaPackage == null then "missing" else ghzingaPackage.version;
  ghzingaPackagePath = if ghzingaPackage == null then "/missing-ghzinga" else toString ghzingaPackage;
  syncHerdrPluginsPackage = lib.findFirst (
    package: (package.pname or (package.name or null)) == "sync-herdr-plugins"
  ) null homePackages;
  hasBogusGhzingaPackage = lib.any (package: (package.pname or null) == "ghzinga-bogus") homePackages;
  vimHerdrNavigationConfigSource =
    desktopHome.xdg.configFile."nvim/after/plugin/herdr_nav.lua".source;
  fishInteractiveShellInitFile = pkgs.writeText "britton-desktop-fish-init" desktopHome.programs.fish.interactiveShellInit;
  herdrPackage = lib.findFirst (
    package: (package.pname or null) == "herdr"
  ) null desktopConfig.environment.systemPackages;
  herdrPackageVersion = if herdrPackage == null then "missing" else herdrPackage.version;
  herdrPackagePath = if herdrPackage == null then "/missing-herdr" else toString herdrPackage;
  herdrPluginBundle = if herdrPackage == null then null else herdrPackage.pluginBundle or null;
  herdrPluginBundlePath =
    if herdrPluginBundle == null then
      "/missing-herdr-plugin-bundle"
    else
      "${herdrPluginBundle}/plugins.json";
  patchedHerdrPackage = if herdrPackage == null then null else herdrPackage.patchedPackage or null;
  patchedHerdrPackagePath =
    if patchedHerdrPackage == null then "/missing-patched-herdr" else toString patchedHerdrPackage;
  expectedBundledPluginIds =
    if herdrPackage == null then [ ] else herdrPackage.expectedPluginIds or [ ];
  requiredBundledPluginArtifacts =
    if herdrPackage == null then [ ] else herdrPackage.requiredPluginArtifacts or [ ];
  bundledPluginSources = if herdrPackage == null then [ ] else herdrPackage.pluginSources or [ ];
  bundledPluginRuntimePackages =
    if herdrPackage == null then [ ] else herdrPackage.runtimePackages or [ ];
  hasExpectedBundledPluginSources = bundledPluginSources == workflowPluginSources;
  expectedBundledPluginIdsJson = builtins.toJSON (
    builtins.sort builtins.lessThan expectedBundledPluginIds
  );
  expectedBundledPluginCount = builtins.length expectedBundledPluginIds;
  mutableFixturePluginId = "example.mutable";
  duplicateFixturePluginId = "mirror";
  expectedMutablePluginCount = 1;
  expectedMergedPluginCount = expectedBundledPluginCount + expectedMutablePluginCount;
  hasCompatibleHerdrPackage =
    herdrPackage != null && lib.versionAtLeast herdrPackageVersion minimumPueueHerdrVersion;
  herdrConfigSource = desktopHome.xdg.configFile."herdr/config.toml".source;
  activationScripts = lib.mapAttrsToList (_name: entry: entry.data or "") desktopHome.home.activation;
  hasHerdrPluginActivationMutation = lib.any (
    script: lib.hasInfix "herdr plugin link" script || lib.hasInfix "herdr plugin install" script
  ) activationScripts;
  wildcardGestureEdge = "*";
  aspen3TouchpadTapOverride = aspen3Home.input.touchpad.hostOverrides.aspen3.tap or true;
  aspen3SystemTouchpadTapping = aspen3Config.services.libinput.touchpad.tapping;
  aspen3NiriInstallActivation = aspen3Home.home.activation.installNiriConfig.data;
  aspen3NiriInstallActivationFile = pkgs.writeText "aspen3-install-niri-config" aspen3NiriInstallActivation;
  aspen3HerdrAppPackage = findHomePackageNamed herdrAppPackageName aspen3Home;
  aspen3HerdrAppVersion =
    if aspen3HerdrAppPackage == null then "missing" else aspen3HerdrAppPackage.version;
  aspen3HerdrAppExecutable =
    if aspen3HerdrAppPackage == null then
      "/missing-herdr-app/bin/herdr-app"
    else
      "${aspen3HerdrAppPackage}/bin/herdr-app";
  aspen3WildcardMultiFingerBindings = lib.filter (
    binding: binding.fingers > 1 && binding.edge == wildcardGestureEdge
  ) aspen3Home.gestures.lisgd.bindings;

  boolString = value: if value then "true" else "false";

  libreWolfSearchConfiguration =
    pkgs.runCommand "librewolf-search-configuration"
      {
        libreWolfExecutable = aspen3LibreWolfExecutable;
        desktopLibreWolfExecutable = "${findHomePackageNamed libreWolfPackageName desktopHome}/bin/librewolf";
      }
      ''
        set -eu

        if [ ! -x "$libreWolfExecutable" ]; then
          echo "positive: aspen3 must install the managed LibreWolf executable" >&2
          exit 1
        fi

        browser_binary="$(${pkgs.gnused}/bin/sed -n 's|^exec \(/nix/store/[^ ]*/bin/librewolf\) "\$@"$|\1|p' "$libreWolfExecutable")"
        if [ -z "$browser_binary" ]; then
          echo "positive: the LibreWolf launcher must reference its configured browser" >&2
          exit 1
        fi

        browser_root="''${browser_binary%/bin/librewolf}"
        preferences="$browser_root/lib/librewolf/mozilla.cfg"
        policies="$browser_root/lib/librewolf/distribution/policies.json"

        if ! ${pkgs.gnugrep}/bin/grep -Fq 'librewolf.services.settings.allowedCollectionsFromDump' "$preferences"; then
          echo "positive: LibreWolf must preserve its Remote Settings dump allowlist" >&2
          exit 1
        fi
        if ! ${pkgs.gnugrep}/bin/grep -Fq 'main/search-config-v2' "$preferences"; then
          echo "positive: LibreWolf must admit its packaged search engine data" >&2
          exit 1
        fi
        if ! ${pkgs.jq}/bin/jq -e '
          .policies.SearchEngines.Default == "Onix Search"
          and any(.policies.SearchEngines.Add[]; .Name == "Kagi")
          and any(.policies.SearchEngines.Add[]; .Name == "Onix Search" and .URLTemplate == "https://aspen1.bison-tailor.ts.net/search?q={searchTerms}")
          and all(.policies.SearchEngines.Add[]; (.URLTemplate | contains("token=")) | not)
        ' "$policies" >/dev/null; then
          echo "positive: Aspen3 must default to credential-free Onix Search and retain direct Kagi" >&2
          exit 1
        fi
        if ! ${pkgs.jq}/bin/jq -e '.policies.DisableTelemetry == true' "$policies" >/dev/null; then
          echo "positive: LibreWolf must preserve its upstream privacy policy" >&2
          exit 1
        fi
        if ! ${pkgs.jq}/bin/jq -e '
          .policies.ExtensionSettings["*"].installation_mode == "blocked"
        ' "$policies" >/dev/null; then
          echo "negative: upstream policies must not weaken managed extension blocking" >&2
          exit 1
        fi

        desktop_binary="$(${pkgs.gnused}/bin/sed -n 's|^exec \(/nix/store/[^ ]*/bin/librewolf\) "\$@"$|\1|p' "$desktopLibreWolfExecutable")"
        desktop_root="''${desktop_binary%/bin/librewolf}"
        if ! ${pkgs.jq}/bin/jq -e '
          .policies.SearchEngines.Default == "Kagi"
          and all(.policies.SearchEngines.Add[]; .Name != "Onix Search")
        ' "$desktop_root/lib/librewolf/distribution/policies.json" >/dev/null; then
          echo "negative: Aspen3 search policy must not change the desktop browser" >&2
          exit 1
        fi

        cat > "$out" <<EOF
        LibreWolf search configuration check
        positive: packaged search engine data is admitted
        positive: Onix Search is the Aspen3 default, with direct Kagi available
        negative: the desktop browser keeps Kagi and no credential enters a URL
        positive: upstream privacy policy is present
        negative: manual extension installation remains blocked
        EOF
      '';

  kacheWrapperWorkspaceWrapperBypass = pkgs.runCommand "kache-wrapper-workspace-wrapper-bypass" { } ''
    set -eu

    cargo_config=${lib.escapeShellArg cargoConfigSource}
    wrapper="$(${pkgs.gnused}/bin/sed -n 's/^rustc-wrapper = "\(.*\)"$/\1/p' "$cargo_config")"
    if [ -z "$wrapper" ]; then
      echo "positive: managed Cargo config must declare rustc-wrapper" >&2
      exit 1
    fi
    if [ ! -x "$wrapper" ]; then
      echo "positive: managed Cargo rustc-wrapper must be executable: $wrapper" >&2
      exit 1
    fi

    rustc=${pkgs.rustc}/bin/rustc
    KACHE_DISABLED=1 "$wrapper" "$rustc" -vV > "$TMPDIR/rustc-version.txt"
    if ! ${pkgs.gnugrep}/bin/grep -Fq "rustc" "$TMPDIR/rustc-version.txt"; then
      echo "positive: normal rustc passthrough did not print rustc version" >&2
      exit 1
    fi

    workspace_wrapper="$TMPDIR/fake-workspace-wrapper"
    workspace_wrapper_log="$TMPDIR/fake-workspace-wrapper.log"
    cat > "$workspace_wrapper" <<'EOF'
    #!${pkgs.runtimeShell}
    set -eu
    printf '%s\n' "$@" > "$FAKE_WORKSPACE_WRAPPER_LOG"
    EOF
    chmod +x "$workspace_wrapper"

    RUSTC_WORKSPACE_WRAPPER="$workspace_wrapper" \
      FAKE_WORKSPACE_WRAPPER_LOG="$workspace_wrapper_log" \
      "$wrapper" "$workspace_wrapper" "$rustc" -vV
    if ! ${pkgs.gnugrep}/bin/grep -Fxq "$rustc" "$workspace_wrapper_log"; then
      echo "positive: workspace-wrapper chain did not receive rustc as first argument" >&2
      exit 1
    fi

    if "$wrapper" > "$TMPDIR/missing-arg.stdout" 2> "$TMPDIR/missing-arg.stderr"; then
      echo "negative: missing rustc argument unexpectedly succeeded" >&2
      exit 1
    fi
    if ! ${pkgs.gnugrep}/bin/grep -Fq "expected rustc path as first argument" "$TMPDIR/missing-arg.stderr"; then
      echo "negative: missing rustc argument did not report the expected error" >&2
      cat "$TMPDIR/missing-arg.stderr" >&2
      exit 1
    fi

    touch $out
  '';

  kacheWrapperLockfileImmutability =
    let
      userHomePackagePaths = lib.concatMapStringsSep "\n" toString (
        lib.concatMap (home: home.home.packages) (builtins.attrValues brittonrDevHomes)
      );
      userHomePackagePathsFile = pkgs.writeText "kache-user-home-packages.txt" userHomePackagePaths;
    in
    pkgs.runCommand "kache-wrapper-lockfile-immutability"
      {
        nativeBuildInputs = [
          pkgs.cargo
          pkgs.coreutils
          pkgs.gnugrep
          pkgs.gnused
          pkgs.kache
          pkgs.rustc
        ];
      }
      ''
        set -eu

        desktop_wrapper="$(sed -n 's/^rustc-wrapper = "\(.*\)"$/\1/p' ${lib.escapeShellArg cargoConfigSource})"
        aspen1_wrapper="$(sed -n 's/^rustc-wrapper = "\(.*\)"$/\1/p' ${lib.escapeShellArg aspen1CargoConfigSource})"
        aspen3_wrapper="$(sed -n 's/^rustc-wrapper = "\(.*\)"$/\1/p' ${lib.escapeShellArg aspen3CargoConfigSource})"

        if [ -z "$desktop_wrapper" ] || [ ! -x "$desktop_wrapper" ]; then
          echo "positive: managed Cargo rustc-wrapper must be executable" >&2
          exit 1
        fi
        if [ "$desktop_wrapper" != "$aspen1_wrapper" ] || [ "$desktop_wrapper" != "$aspen3_wrapper" ]; then
          echo "positive: britton-desktop, aspen1, and aspen3 must share the managed kache wrapper" >&2
          exit 1
        fi

        shim_bin="$(sed -n 's|^.*export PATH="\(/nix/store/[^"]*-cargo/bin\):\$PATH".*$|\1|p' "$desktop_wrapper" | head -n 1)"
        if [ -z "$shim_bin" ] || [ ! -x "$shim_bin/cargo" ]; then
          echo "positive: cargo-rustc-kache-wrapper must prepend its read-only cargo shim to PATH" >&2
          exit 1
        fi
        shim_root="''${shim_bin%/bin}"
        if grep -Fxq "$shim_root" ${lib.escapeShellArg userHomePackagePathsFile}; then
          echo "negative: the read-only kache cargo shim must not be installed in user home.packages" >&2
          exit 1
        fi
        if ! grep -Fq "export KACHE_CONFIG=/etc/kache-rustfs/config.toml" "$desktop_wrapper"; then
          echo "positive: cargo-rustc-kache-wrapper must unconditionally pin KACHE_CONFIG to host policy" >&2
          exit 1
        fi

        export HOME="$TMPDIR/home"
        mkdir -p "$HOME"

        scaffold_ws() {
          local ws="$1"
          mkdir -p "$ws/src" "$ws/vendor/foo/src" "$ws/vendor/bar/src"
          cat > "$ws/Cargo.toml" <<'EOF'
        [package]
        name = "ws"
        version = "0.1.0"
        edition = "2021"

        [dependencies]
        foo = { path = "vendor/foo" }
        bar = { path = "vendor/bar" }
        EOF
          cat > "$ws/src/lib.rs" <<'EOF'
        pub fn combined() -> u32 { foo::val() + bar::val() }
        EOF

          cat > "$ws/vendor/foo/Cargo.toml" <<'EOF'
        [package]
        name = "foo"
        version = "0.1.0"
        edition = "2021"

        [workspace]
        EOF
          cat > "$ws/vendor/foo/src/lib.rs" <<'EOF'
        pub fn val() -> u32 { 42 }
        EOF
          cat > "$ws/vendor/foo/Cargo.lock" <<'EOF'
        # sentinel vendored lockfile
        version = 3

        [[package]]
        name = "foo"
        version = "0.0.9"
        EOF

          cat > "$ws/vendor/bar/Cargo.toml" <<'EOF'
        [package]
        name = "bar"
        version = "0.1.0"
        edition = "2021"

        [workspace]
        EOF
          cat > "$ws/vendor/bar/src/lib.rs" <<'EOF'
        pub fn val() -> u32 { 7 }
        EOF

          cargo generate-lockfile --offline --manifest-path "$ws/Cargo.toml" >/dev/null 2>&1
        }

        rustc_bin="${pkgs.rustc}/bin/rustc"
        cargo_bin="${pkgs.cargo}/bin/cargo"

        # 1. Direct shim contract checks (positive & negative).
        ws_shim="$TMPDIR/ws-shim"
        scaffold_ws "$ws_shim"
        foo_lock_before="$(sha256sum "$ws_shim/vendor/foo/Cargo.lock" | cut -d' ' -f1)"
        ws_lock_before="$(sha256sum "$ws_shim/Cargo.lock" | cut -d' ' -f1)"

        if PATH="$shim_bin:$PATH" CARGO="$cargo_bin" "$shim_bin/cargo" metadata --format-version 1 --manifest-path "$ws_shim/vendor/foo/Cargo.toml" >/dev/null 2>&1; then
          echo "negative: read-only cargo shim must reject stale vendored Cargo.lock under --frozen" >&2
          exit 1
        fi
        foo_lock_after="$(sha256sum "$ws_shim/vendor/foo/Cargo.lock" | cut -d' ' -f1)"
        if [ "$foo_lock_before" != "$foo_lock_after" ]; then
          echo "negative: read-only cargo shim mutated vendor/foo/Cargo.lock" >&2
          exit 1
        fi

        if PATH="$shim_bin:$PATH" CARGO="$cargo_bin" "$shim_bin/cargo" metadata --format-version 1 --manifest-path "$ws_shim/vendor/bar/Cargo.toml" >/dev/null 2>&1; then
          echo "negative: read-only cargo shim must reject missing vendored Cargo.lock under --frozen" >&2
          exit 1
        fi
        if [ -e "$ws_shim/vendor/bar/Cargo.lock" ]; then
          echo "negative: read-only cargo shim created vendor/bar/Cargo.lock" >&2
          exit 1
        fi

        PATH="$shim_bin:$PATH" CARGO="$cargo_bin" "$shim_bin/cargo" metadata --format-version 1 --manifest-path "$ws_shim/Cargo.toml" > "$TMPDIR/ws-meta.json"
        if ! grep -Fq '"name":"ws"' "$TMPDIR/ws-meta.json"; then
          echo "positive: read-only cargo shim must resolve valid locked workspace metadata" >&2
          exit 1
        fi
        ws_lock_after="$(sha256sum "$ws_shim/Cargo.lock" | cut -d' ' -f1)"
        if [ "$ws_lock_before" != "$ws_lock_after" ]; then
          echo "negative: read-only cargo shim mutated workspace Cargo.lock" >&2
          exit 1
        fi

        # 2. Negative control on kache 0.16.0: prove unwrapped kache triggers the bug.
        ${lib.optionalString (pkgs.kache.version == "0.16.0") ''
            ws_raw="$TMPDIR/ws-raw"
            scaffold_ws "$ws_raw"
            raw_cache="$TMPDIR/rc"
            raw_remote="$TMPDIR/rr"
            raw_out="$TMPDIR/ro/.cargo-target/debug/deps"
            mkdir -p "$raw_cache" "$raw_remote" "$raw_out"
            raw_cfg="$TMPDIR/raw-kache.toml"
            cat > "$raw_cfg" <<EOF
          [cache]
          local_store = "$raw_cache"
          prefetch_enabled = false

          [cache.remote]
          type = "filesystem"
          path = "$raw_remote"
          EOF

            raw_before="$(sha256sum "$ws_raw/vendor/foo/Cargo.lock" | cut -d' ' -f1)"
            (
              cd "$ws_raw"
              CARGO_MANIFEST_DIR="$ws_raw/vendor/foo" \
                KACHE_CONFIG="$raw_cfg" \
                kache "$rustc_bin" \
                --crate-name foo \
                --edition=2021 \
                "$ws_raw/vendor/foo/src/lib.rs" \
                --crate-type lib \
                --emit=dep-info,metadata,link \
                --out-dir "$raw_out"
            )
            KACHE_CONFIG="$raw_cfg" kache daemon stop >/dev/null 2>&1 || true
            raw_after="$(sha256sum "$ws_raw/vendor/foo/Cargo.lock" | cut -d' ' -f1)"
            if [ "$raw_before" = "$raw_after" ]; then
              echo "negative-control: expected unwrapped kache 0.16.0 to reproduce vendor/foo/Cargo.lock mutation" >&2
              exit 1
            fi
        ''}

        # 3. End-to-end check with the managed cargo-rustc-kache-wrapper and a live kache daemon.
        ws_wrap="$TMPDIR/ws-wrap"
        scaffold_ws "$ws_wrap"
        wrap_cache="$TMPDIR/wc"
        wrap_remote="$TMPDIR/wr"
        wrap_out="$TMPDIR/wo/.cargo-target/debug/deps"
        mkdir -p "$wrap_cache" "$wrap_remote" "$wrap_out"
        wrap_cfg="$TMPDIR/wrap-kache.toml"
        cat > "$wrap_cfg" <<EOF
        [cache]
        daemon_idle_timeout_secs = 0
        local_store = "$wrap_cache"
        prefetch_enabled = false

        [cache.remote]
        type = "filesystem"
        path = "$wrap_remote"
        EOF

        daemon_pid=""
        cleanup_daemon() {
          KACHE_CONFIG="$wrap_cfg" kache daemon stop >/dev/null 2>&1 || true
          if [ -n "$daemon_pid" ]; then
            kill "$daemon_pid" >/dev/null 2>&1 || true
            wait "$daemon_pid" >/dev/null 2>&1 || true
          fi
        }
        trap cleanup_daemon EXIT

        KACHE_CONFIG="$wrap_cfg" kache daemon run >/dev/null 2>&1 &
        daemon_pid="$!"
        for _ in $(seq 1 100); do
          if [ -S "$wrap_cache/daemon.sock" ]; then
            break
          fi
          sleep 0.05
        done
        if [ ! -S "$wrap_cache/daemon.sock" ]; then
          echo "positive: test kache daemon did not create daemon.sock" >&2
          exit 1
        fi

        wrap_foo_before="$(sha256sum "$ws_wrap/vendor/foo/Cargo.lock" | cut -d' ' -f1)"
        wrap_ws_before="$(sha256sum "$ws_wrap/Cargo.lock" | cut -d' ' -f1)"

        # Repoint only the pinned KACHE_CONFIG path in a copy of the exact deployed wrapper
        # so the Nix sandbox can run against the test daemon without relaxing the host pin.
        test_wrapper="$TMPDIR/cargo-rustc-kache-wrapper-sandbox"
        sed "s|export KACHE_CONFIG=/etc/kache-rustfs/config.toml|export KACHE_CONFIG='$wrap_cfg'|" "$desktop_wrapper" > "$test_wrapper"
        chmod +x "$test_wrapper"
        if ! grep -Fq "export KACHE_CONFIG='$wrap_cfg'" "$test_wrapper"; then
          echo "positive: sandbox wrapper copy did not repoint pinned KACHE_CONFIG" >&2
          exit 1
        fi

        # Cold compile of vendored crate with stale Cargo.lock (triggers build_intent discovery).
        # Pass a bogus inherited KACHE_CONFIG to also verify the wrapper's unconditional pin wins.
        (
          cd "$ws_wrap"
          CARGO="$cargo_bin" \
            CARGO_MANIFEST_DIR="$ws_wrap/vendor/foo" \
            KACHE_CACHE_DIR="$wrap_cache" \
            KACHE_CONFIG="$TMPDIR/stale-devshell-kache.toml" \
            "$test_wrapper" "$rustc_bin" \
            --crate-name foo \
            --edition=2021 \
            "$ws_wrap/vendor/foo/src/lib.rs" \
            --crate-type lib \
            --emit=dep-info,metadata,link \
            --out-dir "$wrap_out"
        )

        if [ ! -f "$wrap_out/libfoo.rlib" ]; then
          echo "positive: managed wrapper did not produce libfoo.rlib" >&2
          exit 1
        fi
        wrap_foo_after="$(sha256sum "$ws_wrap/vendor/foo/Cargo.lock" | cut -d' ' -f1)"
        if [ "$wrap_foo_before" != "$wrap_foo_after" ]; then
          echo "negative: managed wrapper mutated vendor/foo/Cargo.lock" >&2
          exit 1
        fi
        wrap_ws_after="$(sha256sum "$ws_wrap/Cargo.lock" | cut -d' ' -f1)"
        if [ "$wrap_ws_before" != "$wrap_ws_after" ]; then
          echo "negative: managed wrapper mutated workspace Cargo.lock" >&2
          exit 1
        fi

        # Clear session markers so build_intent discovery runs again for vendor/bar (no Cargo.lock)
        # and also exercise PATH fallback when CARGO is unset.
        rm -rf "$wrap_cache/.build-sessions" "$wrap_cache/.build-session"
        (
          cd "$ws_wrap"
          env -u CARGO \
            CARGO_MANIFEST_DIR="$ws_wrap/vendor/bar" \
            KACHE_CACHE_DIR="$wrap_cache" \
            KACHE_CONFIG="$TMPDIR/stale-devshell-kache.toml" \
            "$test_wrapper" "$rustc_bin" \
            --crate-name bar \
            --edition=2021 \
            "$ws_wrap/vendor/bar/src/lib.rs" \
            --crate-type lib \
            --emit=dep-info,metadata,link \
            --out-dir "$wrap_out"
        )

        if [ ! -f "$wrap_out/libbar.rlib" ]; then
          echo "positive: managed wrapper did not produce libbar.rlib" >&2
          exit 1
        fi
        if [ -e "$ws_wrap/vendor/bar/Cargo.lock" ]; then
          echo "negative: managed wrapper created vendor/bar/Cargo.lock" >&2
          exit 1
        fi

        # Warm compile: remove output artifacts and confirm kache still restores from cache.
        rm -f "$wrap_out/libfoo.rlib" "$wrap_out/libfoo.rmeta" "$wrap_out/foo.d"
        (
          cd "$ws_wrap"
          CARGO="$cargo_bin" \
            CARGO_MANIFEST_DIR="$ws_wrap/vendor/foo" \
            KACHE_CACHE_DIR="$wrap_cache" \
            KACHE_CONFIG="$TMPDIR/stale-devshell-kache.toml" \
            KACHE_LOG="kache=debug" \
            "$test_wrapper" "$rustc_bin" \
            --crate-name foo \
            --edition=2021 \
            "$ws_wrap/vendor/foo/src/lib.rs" \
            --crate-type lib \
            --emit=dep-info,metadata,link \
            --out-dir "$wrap_out" \
            2> "$TMPDIR/warm-kache.log"
        )

        if [ ! -f "$wrap_out/libfoo.rlib" ]; then
          echo "positive: warm kache restore did not recreate libfoo.rlib" >&2
          exit 1
        fi
        if ! grep -Fq "local cache hit for foo" "$TMPDIR/warm-kache.log"; then
          echo "positive: warm compile through managed wrapper did not hit local kache" >&2
          cat "$TMPDIR/warm-kache.log" >&2
          exit 1
        fi
        wrap_foo_warm="$(sha256sum "$ws_wrap/vendor/foo/Cargo.lock" | cut -d' ' -f1)"
        if [ "$wrap_foo_before" != "$wrap_foo_warm" ]; then
          echo "negative: warm compile mutated vendor/foo/Cargo.lock" >&2
          exit 1
        fi

        cat > "$out" <<EOF
        Kache wrapper lockfile immutability check
        positive: britton-desktop, aspen1, and aspen3 share the managed wrapper
        positive: read-only cargo shim resolves valid locked workspace metadata
        positive: managed wrapper compiles vendored crates and hits local cache on rebuild
        negative: read-only cargo shim is excluded from user home.packages
        negative: stale vendor/foo/Cargo.lock is never mutated and missing vendor/bar/Cargo.lock is never created
        EOF
      '';

  # Positive and negative coverage for
  # r[verify onix.britton-desktop.herdr.pueue.version],
  # r[verify onix.britton-desktop.herdr.pueue.bindings],
  # r[verify onix.britton-desktop.herdr.pueue.sidebar_overview],
  # r[verify onix.britton-desktop.herdr.pueue.ownership], and
  # r[verify onix.britton-desktop.herdr.pueue.validation].
  herdrPueueDashboard = pkgs.runCommand "herdr-pueue-dashboard" { } ''
    set -eu

    ${lib.optionalString (!hasCompatibleHerdrPackage) ''
      echo "positive: Herdr ${herdrPackageVersion} must be at least ${minimumPueueHerdrVersion}" >&2
      exit 1
    ''}

    herdr_config=${herdrConfigSource}
    if ! ${pkgs.gnugrep}/bin/grep -Fq '${pueuePopupActionId}' "$herdr_config"; then
      echo "positive: rendered Herdr config must contain the Pueue popup action" >&2
      exit 1
    fi
    if ! ${pkgs.gnugrep}/bin/grep -Fq '${pueueSplitActionId}' "$herdr_config"; then
      echo "positive: rendered Herdr config must contain the Pueue split action" >&2
      exit 1
    fi
    if ! ${pkgs.gnugrep}/bin/grep -Fq 'key = "${pueuePopupKey}"' "$herdr_config"; then
      echo "positive: rendered Herdr config must contain the Pueue popup key" >&2
      exit 1
    fi
    if ! ${pkgs.gnugrep}/bin/grep -Fq 'key = "${pueueSplitKey}"' "$herdr_config"; then
      echo "positive: rendered Herdr config must contain the Pueue split key" >&2
      exit 1
    fi
    if ! ${pkgs.gnugrep}/bin/grep -Fq '${pueueStatusToken}' "$herdr_config"; then
      echo "positive: rendered Herdr config must contain the Pueue status token" >&2
      exit 1
    fi
    if ! ${pkgs.gnugrep}/bin/grep -Fq '${pueueFirstRunningToken}' "$herdr_config"; then
      echo "positive: rendered Herdr config must contain the first Pueue running-task token" >&2
      exit 1
    fi
    if ! ${pkgs.gnugrep}/bin/grep -Fq '${pueueSecondRunningToken}' "$herdr_config"; then
      echo "positive: rendered Herdr config must contain the second Pueue running-task token" >&2
      exit 1
    fi
    if ${pkgs.gnugrep}/bin/grep -Fq '${unsafePueueEnvironmentToken}' "$herdr_config"; then
      echo "negative: rendered Herdr config must not request Pueue environment metadata" >&2
      exit 1
    fi
    if ${pkgs.gnugrep}/bin/grep -Fq '${invalidPueueActionId}' "$herdr_config"; then
      echo "negative: rendered Herdr config must reject invalid Pueue actions" >&2
      exit 1
    fi
    if ${pkgs.gnugrep}/bin/grep -Fq '${pueuePluginLinkSource}' "$herdr_config"; then
      echo "negative: runtime plugin link sources must not enter Herdr config" >&2
      exit 1
    fi
    ${lib.optionalString hasHerdrPluginActivationMutation ''
      echo "negative: Home Manager activation must not mutate Herdr plugin state" >&2
      exit 1
    ''}

    touch "$out"
  '';

  # Positive and negative coverage for
  # r[verify onix.britton-desktop.herdr.wrapper.plugins],
  # r[verify onix.britton-desktop.herdr.wrapper.registry],
  # r[verify onix.britton-desktop.herdr.wrapper.install],
  # r[verify onix.britton-desktop.herdr.wrapper.ownership], and
  # r[verify onix.britton-desktop.herdr.wrapper.validation].
  herdrWorkflowPlugins = pkgs.runCommand "herdr-workflow-plugins" { } ''
    set -eu

    ${lib.optionalString (ghzingaPackageVersion != expectedGhzingaVersion) ''
      echo "positive: ghzinga version ${ghzingaPackageVersion} must equal ${expectedGhzingaVersion}" >&2
      exit 1
    ''}
    if [ ! -x '${ghzingaPackagePath}/bin/gzg' ]; then
      echo "positive: ghzinga package must contain gzg" >&2
      exit 1
    fi
    if [ ! -x '${ghzingaPackagePath}/bin/ghzinga' ]; then
      echo "positive: ghzinga package must contain ghzinga" >&2
      exit 1
    fi
    ${lib.optionalString hasBogusGhzingaPackage ''
      echo "negative: Home Manager package list must not contain ghzinga-bogus" >&2
      exit 1
    ''}
    ${lib.optionalString (syncHerdrPluginsPackage != null) ''
      echo "negative: Home Manager must not install sync-herdr-plugins" >&2
      exit 1
    ''}
    ${lib.optionalString (!hasExpectedBundledPluginSources) ''
      echo "negative: bundled plugin source pins must match the reviewed source list" >&2
      exit 1
    ''}
    ${lib.optionalString (!hasCompatibleHerdrPackage) ''
      echo "positive: wrapped Herdr ${herdrPackageVersion} must be at least ${minimumPueueHerdrVersion}" >&2
      exit 1
    ''}
    ${lib.optionalString (herdrPluginBundle == null) ''
      echo "positive: wrapped Herdr must expose its plugin bundle" >&2
      exit 1
    ''}
    ${lib.optionalString (patchedHerdrPackage == null) ''
      echo "positive: wrapped Herdr must expose its patched base package" >&2
      exit 1
    ''}

    wrapper=${lib.escapeShellArg "${herdrPackagePath}/bin/herdr"}
    registry=${lib.escapeShellArg herdrPluginBundlePath}
    if [ ! -x "$wrapper" ]; then
      echo "positive: wrapped Herdr executable must exist" >&2
      exit 1
    fi
    if [ ! -f "$registry" ]; then
      echo "positive: static Herdr plugin registry must exist" >&2
      exit 1
    fi
    if ! ${pkgs.gnugrep}/bin/grep -Fq 'HERDR_STATIC_PLUGIN_REGISTRY' "$wrapper"; then
      echo "positive: Herdr wrapper must select the static plugin registry" >&2
      exit 1
    fi
    if ${pkgs.gnugrep}/bin/grep -Eq 'herdr plugin (install|link)|sync-herdr-plugins' "$wrapper"; then
      echo "negative: Herdr wrapper must not mutate plugin registration" >&2
      exit 1
    fi
    if ${pkgs.gnugrep}/bin/grep -Eq 'XDG_(CONFIG|STATE)_HOME=' "$wrapper"; then
      echo "negative: Herdr wrapper must not replace mutable XDG directories" >&2
      exit 1
    fi
    ${lib.concatMapStringsSep "\n" (runtimePackage: ''
      if ! ${pkgs.gnugrep}/bin/grep -Fq ${lib.escapeShellArg (toString runtimePackage)} "$wrapper"; then
        echo "positive: Herdr wrapper PATH is missing ${runtimePackage.pname or runtimePackage.name}" >&2
        exit 1
      fi
    '') bundledPluginRuntimePackages}

    ${lib.concatMapStringsSep "\n" (artifact: ''
      if [ ! -e ${lib.escapeShellArg artifact} ]; then
        echo "positive: bundled plugin artifact is missing: ${artifact}" >&2
        exit 1
      fi
    '') requiredBundledPluginArtifacts}

    export HOME="$TMPDIR/home"
    export XDG_CONFIG_HOME="$TMPDIR/config"
    export XDG_STATE_HOME="$TMPDIR/state"
    unset HERDR_CLIENT_SOCKET_PATH HERDR_SESSION HERDR_SOCKET_PATH
    mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME"

    "$wrapper" plugin list --json > "$TMPDIR/static-plugins.json"
    static_ids="$(${pkgs.jq}/bin/jq -c '[.result.plugins[].plugin_id] | sort' "$TMPDIR/static-plugins.json")"
    if [ "$static_ids" != ${lib.escapeShellArg expectedBundledPluginIdsJson} ]; then
      echo "positive: wrapped Herdr must load the exact bundled plugin ids" >&2
      exit 1
    fi

    mutable_fixture="$TMPDIR/mutable-plugin"
    mkdir -p "$mutable_fixture"
    cat > "$mutable_fixture/herdr-plugin.toml" <<'EOF'
    id = "${mutableFixturePluginId}"
    name = "Mutable fixture"
    version = "0.1.0"
    min_herdr_version = "0.7.0"
    platforms = ["linux"]
    EOF
    "$wrapper" plugin link "$mutable_fixture" >/dev/null
    "$wrapper" plugin list --json > "$TMPDIR/merged-plugins.json"
    merged_count="$(${pkgs.jq}/bin/jq '.result.plugins | length' "$TMPDIR/merged-plugins.json")"
    if [ "$merged_count" -ne ${toString expectedMergedPluginCount} ]; then
      echo "positive: static and mutable plugin registries must load together" >&2
      exit 1
    fi
    ${pkgs.jq}/bin/jq -e \
      '.result.plugins | any(.plugin_id == "${mutableFixturePluginId}")' \
      "$TMPDIR/merged-plugins.json" >/dev/null

    mutable_registry="$XDG_CONFIG_HOME/herdr/plugins.json"
    mutable_count="$(${pkgs.jq}/bin/jq 'length' "$mutable_registry")"
    if [ "$mutable_count" -ne ${toString expectedMutablePluginCount} ]; then
      echo "negative: mutable registry must not persist static plugin entries" >&2
      exit 1
    fi

    duplicate_fixture="$TMPDIR/duplicate-plugin"
    mkdir -p "$duplicate_fixture"
    cat > "$duplicate_fixture/herdr-plugin.toml" <<'EOF'
    id = "${duplicateFixturePluginId}"
    name = "Mutable duplicate"
    version = "99.0.0"
    min_herdr_version = "0.7.0"
    platforms = ["linux"]
    EOF
    "$wrapper" plugin link "$duplicate_fixture" >/dev/null
    "$wrapper" plugin list --json > "$TMPDIR/duplicate-plugins.json"
    ${pkgs.jq}/bin/jq -e \
      '.result.plugins | any(.plugin_id == "${duplicateFixturePluginId}" and .version == "0.1.14")' \
      "$TMPDIR/duplicate-plugins.json" >/dev/null
    ${pkgs.jq}/bin/jq -e \
      'any(.[]; .plugin_id == "${duplicateFixturePluginId}" and .version == "99.0.0")' \
      "$mutable_registry" >/dev/null

    malformed_root="$TMPDIR/malformed"
    malformed_registry="$TMPDIR/malformed-static.json"
    mkdir -p "$malformed_root/herdr"
    ${pkgs.jq}/bin/jq \
      '[.[] | select(.plugin_id == "${mutableFixturePluginId}")]' \
      "$mutable_registry" > "$malformed_root/herdr/plugins.json"
    printf '%s' 'not valid json' > "$malformed_registry"
    HERDR_STATIC_PLUGIN_REGISTRY="$malformed_registry" \
      XDG_CONFIG_HOME="$malformed_root" \
      ${lib.escapeShellArg "${patchedHerdrPackagePath}/bin/herdr"} plugin list --json \
      > "$TMPDIR/malformed-fallback.json"
    ${pkgs.jq}/bin/jq -e \
      '.result.plugins | any(.plugin_id == "${mutableFixturePluginId}")' \
      "$TMPDIR/malformed-fallback.json" >/dev/null
    if [ "$(< "$malformed_registry")" != 'not valid json' ]; then
      echo "negative: malformed static input must remain unchanged" >&2
      exit 1
    fi

    herdr_config=${herdrConfigSource}
    ${lib.concatMapStringsSep "\n" (binding: ''
      if ! ${pkgs.gnugrep}/bin/grep -Fq '${binding.action}' "$herdr_config"; then
        echo "positive: Herdr config must contain ${binding.action}" >&2
        exit 1
      fi
      if ! ${pkgs.gnugrep}/bin/grep -Fq 'key = "${binding.key}"' "$herdr_config"; then
        echo "positive: Herdr config must contain ${binding.key}" >&2
        exit 1
      fi
    '') workflowPluginBindings}
    if ${pkgs.gnugrep}/bin/grep -Fq '${invalidWorkflowPluginAction}' "$herdr_config"; then
      echo "negative: Herdr config must not contain a bogus workflow plugin action" >&2
      exit 1
    fi
    ${lib.concatMapStringsSep "\n" (plugin: ''
      if ${pkgs.gnugrep}/bin/grep -Fq '${plugin.source}' "$herdr_config"; then
        echo "negative: plugin source locations must not enter Herdr config" >&2
        exit 1
      fi
    '') workflowPluginSources}

    nvim_adapter=${lib.escapeShellArg vimHerdrNavigationConfigSource}
    ${lib.concatMapStringsSep "\n"
      (key: ''
        if ! ${pkgs.gnugrep}/bin/grep -Fq 'map("<C-${key}>"' "$nvim_adapter"; then
          echo "positive: Neovim adapter must map Ctrl+${key}" >&2
          exit 1
        fi
      '')
      [
        "h"
        "j"
        "k"
        "l"
      ]
    }
    if ! ${pkgs.gnugrep}/bin/grep -Fq 'HERDR_BIN_PATH' "$nvim_adapter"; then
      echo "positive: Neovim adapter must use the current Herdr binary" >&2
      exit 1
    fi

    fish_init=${lib.escapeShellArg fishInteractiveShellInitFile}
    if ! ${pkgs.gnugrep}/bin/grep -Fq 'set -gu CDPATH . ~/git' "$fish_init"; then
      echo "positive: Fish must keep CDPATH as a non-exported global" >&2
      exit 1
    fi
    if ${pkgs.gnugrep}/bin/grep -Fq 'set -x CDPATH' "$fish_init"; then
      echo "negative: Fish must not export CDPATH to plugin scripts" >&2
      exit 1
    fi

    ${lib.optionalString hasHerdrPluginActivationMutation ''
      echo "negative: Home Manager activation must not mutate Herdr plugin state" >&2
      exit 1
    ''}

    touch "$out"
  '';

  # r[verify onix.britton-desktop.herdr.collie.plugin]
  # r[verify onix.britton-desktop.herdr.collie.config]
  # r[verify onix.britton-desktop.herdr.collie.service]
  # The package-level Collie tests run in onixpkgs.
  collieIntegration = import ./_collie-herdr-integration-check.nix {
    inherit
      pkgs
      lib
      desktopConfig
      desktopHome
      aspen3Home
      aspen1Home
      ;
    collie = pkgs.collie-herdr;
  };

  assertions = [
    {
      name = "positive: britton-desktop Home Manager stateVersion is ${targetHomeStateVersion}";
      condition = actualHomeStateVersion == targetHomeStateVersion;
    }
    {
      name = "positive: NixOS system.stateVersion remains ${legacyHomeStateVersion}";
      condition = actualSystemStateVersion == legacyHomeStateVersion;
    }
    {
      name = "positive: Neovim Ruby provider is disabled";
      condition = neovimConfig.withRuby == false;
    }
    {
      name = "positive: Neovim Python provider is disabled";
      condition = neovimConfig.withPython3 == false;
    }
    {
      name = "positive: Noctalia selects custom op-xy with pure_black_dark as the dark default";
      condition =
        let
          noctaliaSettings = desktopHome.programs.noctalia.settings or { };
          theme = noctaliaSettings.theme or { };
        in
        theme.source == "custom"
        && theme.custom_palette == "op-xy"
        && theme.mode == "dark"
        && (theme.pure_black_dark or false) == true;
    }
    {
      name = "negative: Noctalia excludes legacy colorSchemes and retired Adwaita custom palette";
      condition =
        let
          noctalia = desktopHome.programs.noctalia;
          noctaliaSettings = noctalia.settings or { };
          theme = noctaliaSettings.theme or { };
          customPalettes = noctalia.customPalettes or { };
        in
        !(noctaliaSettings ? colorSchemes) && !(theme ? builtin) && !(customPalettes ? Adwaita);
    }
    {
      name = "positive: Noctalia enables the built-in helix, kitty, and wezterm templates";
      condition =
        let
          noctaliaSettings = desktopHome.programs.noctalia.settings or { };
          templates = noctaliaSettings.theme.templates or { };
        in
        templates.enable_builtin_templates == true
        && lib.all (t: lib.elem t (templates.builtin_ids or [ ])) [
          "helix"
          "kitty"
          "wezterm"
        ];
    }
    {
      name = "positive: kitty and wezterm consume Noctalia runtime theme outputs";
      condition =
        lib.hasInfix "include themes/noctalia.conf" desktopHome.programs.kitty.extraConfig
        && lib.hasInfix "config.color_scheme = 'Noctalia'" desktopHome.programs.wezterm.extraConfig;
    }
    {
      name = "positive: Home Manager force-replaces wezterm's mutable config";
      condition = desktopHome.xdg.configFile."wezterm/wezterm.lua".force;
    }
    {
      name = "negative: Home Manager does not own Noctalia's wezterm runtime palette";
      condition = !builtins.hasAttr "wezterm/colors/Noctalia.toml" desktopHome.xdg.configFile;
    }
    {
      name = "positive: Noctalia mode hooks reload helix via SIGUSR1 after colors change";
      condition =
        let
          noctaliaSettings = desktopHome.programs.noctalia.settings or { };
          hooks = noctaliaSettings.hooks or { };
          cmds = hooks.colors_changed or [ ];
          hasReload =
            c:
            builtins.isString c
            && builtins.match ".*\\.hx-wrapped.*" c != null
            && builtins.match ".*USR1.*" c != null;
        in
        builtins.isList cmds && builtins.any hasReload cmds;
    }
    {
      name = "negative: Noctalia template config no longer uses the legacy activeTemplates key";
      condition =
        let
          noctaliaSettings = desktopHome.programs.noctalia.settings or { };
        in
        !(noctaliaSettings.templates or { } ? activeTemplates)
        && (noctaliaSettings.theme.templates or { }).enable_builtin_templates == true
        && builtins.elem "helix" ((noctaliaSettings.theme.templates or { }).builtin_ids or [ ]);
    }
    {
      name = "negative: Home Manager stateVersion no longer matches legacy ${legacyHomeStateVersion}";
      condition = actualHomeStateVersion != legacyHomeStateVersion;
    }
    {
      name = "negative: Neovim Ruby provider no longer preserves the legacy enabled default";
      condition = neovimConfig.withRuby != true;
    }
    {
      name = "negative: Neovim Python provider no longer preserves the legacy enabled default";
      condition = neovimConfig.withPython3 != true;
    }
  ];

  palmAssertions = [
    {
      name = "positive: aspen3 host override disables Niri tap-to-click";
      condition = aspen3TouchpadTapOverride == false;
    }
    {
      name = "positive: aspen3 system libinput tapping is disabled";
      condition = aspen3SystemTouchpadTapping == false;
    }
    {
      name = "negative: aspen3 multi-finger touchscreen gestures do not use wildcard edges";
      condition = aspen3WildcardMultiFingerBindings == [ ];
    }
    {
      name = "negative: aspen3 system libinput tapping no longer preserves the inherited enabled default";
      condition = aspen3SystemTouchpadTapping != true;
    }
  ];

  # r[verify onix.aspen3.herdr_app.install]
  # r[verify onix.aspen3.herdr_app.source]
  # r[verify onix.aspen3.herdr_app.scope]
  # r[verify onix.aspen3.herdr_app.core]
  aspen3HerdrAppAssertions = [
    {
      name = "positive: aspen3 installs the Herdr desktop app";
      condition = hasHomePackageNamed herdrAppPackageName aspen3Home;
    }
    {
      name = "negative: britton-desktop does not install the Herdr desktop app";
      condition = !hasHomePackageNamed herdrAppPackageName desktopHome;
    }
    {
      name = "negative: aspen3 excludes a bogus Herdr desktop app package";
      condition = !hasHomePackageNamed invalidHerdrAppPackageName aspen3Home;
    }
  ];

  devToolAssertionsFor =
    expectedName: invalidName:
    lib.concatLists (
      lib.mapAttrsToList (role: home: [
        {
          name = "positive: brittonr ${role} dev profile installs ${expectedName}";
          condition = hasHomePackageNamed expectedName home;
        }
        {
          name = "negative: brittonr ${role} dev profile excludes ${invalidName}";
          condition = !hasHomePackageNamed invalidName home;
        }
      ]) brittonrDevHomes
    );
  cairnSourceAssertions = lib.concatLists (
    lib.mapAttrsToList (role: home: [
      {
        name = "positive: brittonr ${role} Cairn uses the uploaded artifact input";
        condition = lib.any usesUploadedCairnArtifactInput home.home.packages;
      }
      {
        name = "negative: brittonr ${role} excludes Cairn with a remote artifact fetch";
        condition =
          !lib.any (
            package: packageName package == cairnPackageName && !usesUploadedCairnArtifactInput package
          ) home.home.packages;
      }
    ]) brittonrDevHomes
  );
  cairnDevToolAssertions =
    devToolAssertionsFor cairnPackageName invalidCairnPackageName
    ++ cairnSourceAssertions
    ++ (import ./_cairn-cargo-source-checks.nix { inherit self pkgs lib; });
  octetDevToolAssertions = devToolAssertionsFor octetPackageName invalidOctetPackageName;
  secretSpecPriorityAssertions = lib.mapAttrsToList (
    role: home:
    let
      devenvPackage = findHomePackageNamed devenvPackageName home;
      secretSpecPackage = findHomePackageNamed secretSpecPackageName home;
    in
    {
      name = "negative: brittonr ${role} dev profile avoids the secretspec executable conflict";
      condition =
        devenvPackage != null
        && secretSpecPackage != null
        && packagePriority devenvPackage < packagePriority secretSpecPackage;
    }
  ) brittonrDevHomes;
  globalDevToolAssertions =
    devToolAssertionsFor devenvPackageName invalidDevenvPackageName
    ++ devToolAssertionsFor secretSpecPackageName invalidSecretSpecPackageName
    ++ devToolAssertionsFor kliPackageName invalidKliPackageName
    ++ secretSpecPriorityAssertions;

  failedAssertions = lib.filter (assertion: !assertion.condition) assertions;
  failedNames = lib.concatMapStringsSep "; " (assertion: assertion.name) failedAssertions;
  failedPalmAssertions = lib.filter (assertion: !assertion.condition) palmAssertions;
  failedPalmNames = lib.concatMapStringsSep "; " (assertion: assertion.name) failedPalmAssertions;
  failedHerdrAppAssertions = lib.filter (assertion: !assertion.condition) aspen3HerdrAppAssertions;
  failedHerdrAppNames = lib.concatMapStringsSep "; " (
    assertion: assertion.name
  ) failedHerdrAppAssertions;
  failedCairnDevToolAssertions = lib.filter (assertion: !assertion.condition) cairnDevToolAssertions;
  failedCairnDevToolNames = lib.concatMapStringsSep "; " (
    assertion: assertion.name
  ) failedCairnDevToolAssertions;
  failedOctetDevToolAssertions = lib.filter (assertion: !assertion.condition) octetDevToolAssertions;
  failedOctetDevToolNames = lib.concatMapStringsSep "; " (
    assertion: assertion.name
  ) failedOctetDevToolAssertions;
  failedGlobalDevToolAssertions = lib.filter (
    assertion: !assertion.condition
  ) globalDevToolAssertions;
  failedGlobalDevToolNames = lib.concatMapStringsSep "; " (
    assertion: assertion.name
  ) failedGlobalDevToolAssertions;
  report = builtins.toFile "home-manager-2605-migration-report.txt" ''
    Home Manager 26.05 migration check

    Effective values:
    - home-manager.users.brittonr.home.stateVersion = ${actualHomeStateVersion}
    - system.stateVersion = ${actualSystemStateVersion}
    - programs.neovim.withRuby = ${boolString neovimConfig.withRuby}
    - programs.neovim.withPython3 = ${boolString neovimConfig.withPython3}

    Assertions:
    ${lib.concatMapStringsSep "\n" (
      assertion: "- ${assertion.name}: ${if assertion.condition then "PASS" else "FAIL"}"
    ) assertions}
  '';
  palmReport = builtins.toFile "aspen3-input-palm-rejection-report.txt" ''
    aspen3 input palm rejection check

    Effective values:
    - input.touchpad.hostOverrides.aspen3.tap = ${boolString aspen3TouchpadTapOverride}
    - services.libinput.touchpad.tapping = ${boolString aspen3SystemTouchpadTapping}
    - wildcard multi-finger lisgd binding count = ${toString (builtins.length aspen3WildcardMultiFingerBindings)}

    Assertions:
    ${lib.concatMapStringsSep "\n" (
      assertion: "- ${assertion.name}: ${if assertion.condition then "PASS" else "FAIL"}"
    ) palmAssertions}
  '';
  herdrAppReport = builtins.toFile "aspen3-herdr-app-report.txt" ''
    aspen3 Herdr desktop app check

    Effective values:
    - home-manager.users.brittonr.home.packages contains ${herdrAppPackageName} = ${boolString (hasHomePackageNamed herdrAppPackageName aspen3Home)}
    - herdr-app package version = ${aspen3HerdrAppVersion}

    Assertions:
    ${lib.concatMapStringsSep "\n" (
      assertion: "- ${assertion.name}: ${if assertion.condition then "PASS" else "FAIL"}"
    ) aspen3HerdrAppAssertions}
  '';
  cairnDevToolReport = builtins.toFile "brittonr-cairn-dev-tool-report.txt" ''
    brittonr Cairn dev tool check

    Assertions:
    ${lib.concatMapStringsSep "\n" (
      assertion: "- ${assertion.name}: ${if assertion.condition then "PASS" else "FAIL"}"
    ) cairnDevToolAssertions}
  '';
  octetDevToolReport = builtins.toFile "brittonr-octet-dev-tool-report.txt" ''
    brittonr Octet dev tool check

    Assertions:
    ${lib.concatMapStringsSep "\n" (
      assertion: "- ${assertion.name}: ${if assertion.condition then "PASS" else "FAIL"}"
    ) octetDevToolAssertions}
  '';
  globalDevToolReport = builtins.toFile "brittonr-global-dev-tool-report.txt" ''
    brittonr global dev tool check

    Assertions:
    ${lib.concatMapStringsSep "\n" (
      assertion: "- ${assertion.name}: ${if assertion.condition then "PASS" else "FAIL"}"
    ) globalDevToolAssertions}
  '';
in
{
  checks = lib.optionalAttrs (system == "x86_64-linux") {
    home-manager-2605-migration =
      if failedAssertions == [ ] then
        pkgs.runCommand "home-manager-2605-migration" { migrationReport = report; } ''
          cp "$migrationReport" "$out"
        ''
      else
        throw "home-manager-2605-migration failed: ${failedNames}";

    brittonr-cairn-dev-tool =
      if failedCairnDevToolAssertions == [ ] then
        pkgs.runCommand "brittonr-cairn-dev-tool" { inherit cairnDevToolReport; } ''
          cp "$cairnDevToolReport" "$out"
        ''
      else
        throw "brittonr-cairn-dev-tool failed: ${failedCairnDevToolNames}";

    brittonr-octet-dev-tool =
      if failedOctetDevToolAssertions == [ ] then
        pkgs.runCommand "brittonr-octet-dev-tool" { inherit octetDevToolReport; } ''
          cp "$octetDevToolReport" "$out"
        ''
      else
        throw "brittonr-octet-dev-tool failed: ${failedOctetDevToolNames}";

    brittonr-global-dev-tools =
      if failedGlobalDevToolAssertions == [ ] then
        pkgs.runCommand "brittonr-global-dev-tools" { inherit globalDevToolReport; } ''
          cp "$globalDevToolReport" "$out"
        ''
      else
        throw "brittonr-global-dev-tools failed: ${failedGlobalDevToolNames}";

    aspen3-input-palm-rejection =
      if failedPalmAssertions == [ ] then
        pkgs.runCommand "aspen3-input-palm-rejection"
          {
            inherit palmReport;
            niriActivation = aspen3NiriInstallActivationFile;
          }
          ''
            set -eu

            niri_config="$(${pkgs.gnused}/bin/sed -n 's|.*install .* \(/nix/store/[^ ]*-niri-config.kdl\) .*|\1|p' "$niriActivation")"
            if [ -z "$niri_config" ]; then
              echo "positive: aspen3 activation must install the generated Niri config" >&2
              exit 1
            fi
            if ! ${pkgs.gnugrep}/bin/grep -Eq '^[[:space:]]*dwt([[:space:]]|$)' "$niri_config"; then
              echo "positive: rendered aspen3 Niri config must keep disable-while-typing" >&2
              exit 1
            fi
            if ${pkgs.gnugrep}/bin/grep -Eq '^[[:space:]]*tap([[:space:]]|$)' "$niri_config"; then
              echo "negative: rendered aspen3 Niri config must not enable tap-to-click" >&2
              exit 1
            fi

            cp "$palmReport" "$out"
          ''
      else
        throw "aspen3-input-palm-rejection failed: ${failedPalmNames}";

    aspen3-herdr-app =
      if failedHerdrAppAssertions != [ ] then
        throw "aspen3-herdr-app failed: ${failedHerdrAppNames}"
      else
        pkgs.runCommand "aspen3-herdr-app"
          {
            inherit herdrAppReport;
            herdrAppExecutable = aspen3HerdrAppExecutable;
          }
          ''
            set -eu
            export HOME="$TMPDIR"

            if [ ! -x "$herdrAppExecutable" ]; then
              echo "positive: aspen3 must install the Herdr desktop app executable" >&2
              exit 1
            fi

            core_bin_dir="$(${pkgs.gnugrep}/bin/grep -o "/nix/store/[^']*-herdr-core-[^/]*/bin" "$herdrAppExecutable" | head -n 1)"
            if [ -z "$core_bin_dir" ]; then
              echo "positive: the herdr-app wrapper must put herdr-core on the app's PATH" >&2
              exit 1
            fi

            core_version="$("$core_bin_dir/herdr-core" --version 2>/dev/null || true)"
            case "$core_version" in
              "hc "*)
                ;;
              *)
                echo "positive: herdr-core must answer as herdr-core (got '$core_version')" >&2
                exit 1
                ;;
            esac

            app_root="''${herdrAppExecutable%/bin/herdr-app}"
            if [ ! -f "$app_root/share/applications/herdr-app.desktop" ]; then
              echo "positive: herdr-app must ship its desktop entry" >&2
              exit 1
            fi

            cp "$herdrAppReport" "$out"
          '';

    librewolf-search-configuration = libreWolfSearchConfiguration;
    kache-wrapper-workspace-wrapper-bypass = kacheWrapperWorkspaceWrapperBypass;
    kache-wrapper-lockfile-immutability = kacheWrapperLockfileImmutability;
    librewolf-session-persistence =
      pkgs.runCommand "librewolf-session-persistence"
        {
          nativeBuildInputs = [ pkgs.python3 ];
          LIBREWOLF_BINARY = "${findHomePackageNamed libreWolfPackageName desktopHome}/bin/librewolf";
        }
        ''
          python3 ${../tests/test_librewolf_session_persistence.py} -v
          touch "$out"
        '';
    herdr-pueue-dashboard = herdrPueueDashboard;
    herdr-workflow-plugins = herdrWorkflowPlugins;
    collie-integration = collieIntegration;
  };
}
