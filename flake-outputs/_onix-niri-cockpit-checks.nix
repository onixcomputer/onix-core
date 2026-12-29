# Offline end-to-end checks for the OnixOS Niri Cockpit:
#   - 11 Nickel themes + forced `themePackages` evaluations for all 6 new themes (no `GTK_THEME` override)
#   - Single authoritative `onix-theme` (`onix-theme.nix`) wired into `onix-menu` & `fleet-cockpit`
#   - `onix-cockpit.ncl` manifest parity + 3 negative Nickel contract tests
#   - `onix-menu` fake-PATH capability gating, `onix-theme toggle-mode` dispatch, Rio `-e` wrapping,
#     `mantle-exec verify` `--store <dirname> ... <basename>` & honest `0 checked`/exit checks,
#     fail-closed `run`, non-blocking `spawn-detached`, and unmatched fuzzel `--only-match` handling
#   - `noctalia plugins lint` on `fleet-cockpit`
#   - Exact set equality between `onix-keys --json` and rendered Niri KDL on BOTH `aspen3` and `britton-desktop`
#     (including `Mod+Alt+Space`, `Mod+Alt+Slash`, `Mod+Shift+T`, `Mod+Alt+T`, `Mod+Grave`, Continuity, and Earwig)
#   - `niri validate -c` on rendered `aspen3` and `britton-desktop` configs (with `./onix-theme.kdl` absent & populated)
{
  self,
  pkgs,
  lib,
  system,
  ...
}:
let
  aspen3Home = self.nixosConfigurations.aspen3.config.home-manager.users.brittonr;
  desktopHome = self.nixosConfigurations.britton-desktop.config.home-manager.users.brittonr;

  packageName = package: package.pname or (lib.getName package);
  countHomePackagesNamed =
    expectedName: home:
    builtins.length (builtins.filter (package: packageName package == expectedName) home.home.packages);
  hasHomePackageNamed = expectedName: home: countHomePackagesNamed expectedName home >= 1;

  expectedThemeSlugs = [
    "adwaita-dark"
    "adwaita-light"
    "catppuccin-mocha"
    "everblush"
    "gruvbox-dark"
    "kanagawa"
    "nord"
    "onix-obsidian"
    "rose-pine"
    "solarized-dark"
    "tokyo-night"
  ];

  newThemeSlugs = [
    "onix-obsidian"
    "catppuccin-mocha"
    "gruvbox-dark"
    "nord"
    "kanagawa"
    "rose-pine"
  ];

  # Force evaluation of theme.nix's themePackages (GTK theme/icon derivations +
  # wallpaper handling) for every newly added theme slug.
  evalThemeModule =
    slug:
    (self.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = {
        inputs = self.inputs // {
          inherit self;
        };
      };
      modules = [
        ../inventory/home-profiles/brittonr/base/theme-data.nix
        ../inventory/home-profiles/shared/desktop/theme.nix
        {
          home.username = "fixture";
          home.homeDirectory = "/home/fixture";
          home.stateVersion = "26.05";
          theme.active = slug;
        }
      ];
    }).config;

  evaluatedNewThemes = lib.genAttrs newThemeSlugs evalThemeModule;

  assertions = [
    {
      name = "positive: aspen3 installs exactly one onix-theme plus onix-menu and onix-keys";
      condition =
        countHomePackagesNamed "onix-theme" aspen3Home == 1
        && hasHomePackageNamed "onix-menu" aspen3Home
        && hasHomePackageNamed "onix-keys" aspen3Home;
    }
    {
      name = "positive: britton-desktop installs exactly one onix-theme plus onix-menu and onix-keys";
      condition =
        countHomePackagesNamed "onix-theme" desktopHome == 1
        && hasHomePackageNamed "onix-menu" desktopHome
        && hasHomePackageNamed "onix-keys" desktopHome;
    }
    {
      name = "positive: aspen3 exposes cockpit XDG config assets";
      condition =
        (aspen3Home.xdg.configFile ? "onix/cockpit-manifest.json")
        && (aspen3Home.xdg.configFile ? "onix/niri-keybinds.json");
    }
    {
      name = "positive: britton-desktop exposes cockpit XDG config assets";
      condition =
        (desktopHome.xdg.configFile ? "onix/cockpit-manifest.json")
        && (desktopHome.xdg.configFile ? "onix/niri-keybinds.json");
    }
    {
      name = "positive: both hosts evaluate all 11 Nickel themes";
      condition =
        builtins.length (builtins.attrNames aspen3Home.theme.allData) == builtins.length expectedThemeSlugs
        &&
          builtins.length (builtins.attrNames desktopHome.theme.allData) == builtins.length expectedThemeSlugs
        && lib.all (
          slug: aspen3Home.theme.allData ? ${slug} && desktopHome.theme.allData ? ${slug}
        ) expectedThemeSlugs;
    }
    {
      name = "positive: themePackages evaluate cleanly for all 6 new themes without forcing GTK_THEME";
      condition = lib.all (
        slug:
        let
          cfg = evaluatedNewThemes.${slug};
        in
        builtins.isString cfg.gtk.theme.name
        && cfg.gtk.theme.name != ""
        && builtins.isString cfg.gtk.theme.package.drvPath
        && builtins.isString cfg.gtk.iconTheme.name
        && cfg.gtk.iconTheme.name != ""
        && builtins.isString cfg.gtk.iconTheme.package.drvPath
        && builtins.isString cfg.theme.data.gtk.theme.package.drvPath
        && !(cfg.home.sessionVariables ? GTK_THEME)
      ) newThemeSlugs;
    }
    {
      name = "positive: neither host forces GTK_THEME session variable";
      condition =
        !(aspen3Home.home.sessionVariables ? GTK_THEME) && !(desktopHome.home.sessionVariables ? GTK_THEME);
    }
    {
      name = "positive: noctalia-niri-sync watches noctalia.kdl only and requires NIRI_SOCKET";
      condition =
        aspen3Home.systemd.user.paths.noctalia-niri-sync.Path.PathChanged == "%h/.config/niri/noctalia.kdl"
        &&
          desktopHome.systemd.user.paths.noctalia-niri-sync.Path.PathChanged == "%h/.config/niri/noctalia.kdl"
        && aspen3Home.systemd.user.services.noctalia-niri-sync.Unit.ConditionEnvironment == "NIRI_SOCKET"
        && desktopHome.systemd.user.services.noctalia-niri-sync.Unit.ConditionEnvironment == "NIRI_SOCKET";
    }
    {
      name = "positive: darkman delegates dark/light switches to onix-theme on both hosts";
      condition =
        (aspen3Home.services.darkman.darkModeScripts ? onix-theme)
        && (aspen3Home.services.darkman.lightModeScripts ? onix-theme)
        && (desktopHome.services.darkman.darkModeScripts ? onix-theme)
        && (desktopHome.services.darkman.lightModeScripts ? onix-theme);
    }
  ];

  failedAssertions = lib.filter (a: !a.condition) assertions;
  failedNames = lib.concatMapStringsSep "; " (a: a.name) failedAssertions;

  niriPackage = self.inputs.niri.packages.${system}.niri;
  themesSourceDir = ../inventory/home-profiles/shared/desktop/themes;
  cockpitNcl = ../inventory/home-profiles/brittonr/noctalia/cockpit/onix-cockpit.ncl;
  onixDesktopNcl = "${self}/modules/onix-desktop/onix-desktop.ncl";
  onixDesktopWorkflowNcl = "${self}/workflows/onix-desktop-verify.ncl";
  onixMenuNu = ../inventory/home-profiles/brittonr/noctalia/cockpit/onix-menu.nu;
  onixKeysNu = ../inventory/home-profiles/brittonr/noctalia/cockpit/onix-keys.nu;
  onixThemeNu = ../inventory/home-profiles/brittonr/noctalia/onix-theme/onix-theme.nu;

  aspen3NiriActivationFile = pkgs.writeText "aspen3-niri-activation" aspen3Home.home.activation.installNiriConfig.data;
  desktopNiriActivationFile = pkgs.writeText "desktop-niri-activation" desktopHome.home.activation.installNiriConfig.data;
  defaultNiriThemeKdl = "${
    aspen3Home.onix.designTokens.bundles.${aspen3Home.onix.designTokens.defaultPack}
  }/niri-theme.kdl";

  aspen3BrittonrPluginSource =
    (lib.findFirst (s: (s.name or "") == "brittonr")
      (throw "brittonr Noctalia plugin source missing on aspen3")
      aspen3Home.programs.noctalia.settings.plugins.source
    ).location;

  verifyScript = pkgs.writeText "verify-onix-niri-cockpit.nu" ''
    def assert [cond: bool, msg: string] {
      if not $cond {
        error make { msg: $"ASSERTION FAILED: ($msg)" }
      }
    }

    let expected_themes = [
      "adwaita-dark"
      "adwaita-light"
      "catppuccin-mocha"
      "everblush"
      "gruvbox-dark"
      "kanagawa"
      "nord"
      "onix-obsidian"
      "rose-pine"
      "solarized-dark"
      "tokyo-night"
    ]

    # 1. Validate all 11 Nickel themes export clean hex palettes and variants.
    let themes_src = $env.THEMES_SOURCE_DIR
    for slug in $expected_themes {
      let ncl_file = ($themes_src | path join $"($slug).ncl")
      let exported = (^nickel export --format json $ncl_file | from json)
      assert (($exported.name? | default "") | is-not-empty) $"theme ($slug) missing name"
      assert (($exported.variant? | default "") in ["dark", "light"]) $"theme ($slug) invalid variant"
      assert (($exported.bg?.hex? | default "") =~ '^#[0-9a-fA-F]{6}$') $"theme ($slug) invalid bg.hex"
      assert (($exported.fg?.hex? | default "") =~ '^#[0-9a-fA-F]{6}$') $"theme ($slug) invalid fg.hex"
      assert (($exported.accent?.hex? | default "") =~ '^#[0-9a-fA-F]{6}$') $"theme ($slug) invalid accent.hex"
      assert (($exported.border?.hex? | default "") =~ '^#[0-9a-fA-F]{6}$') $"theme ($slug) invalid border.hex"
      assert (($exported.red?.hex? | default "") =~ '^#[0-9a-fA-F]{6}$') $"theme ($slug) invalid red.hex"
    }

    # 2. Validate onix-cockpit.ncl positive parity AND 3 negative Nickel contract tests.
    let cockpit_native = (^nickel export --format json $env.COCKPIT_NCL | from json)
    let cockpit_wasm = (open --raw $env.COCKPIT_MANIFEST_JSON | from json)
    assert ($cockpit_native == $cockpit_wasm) "nickel export and WASM eval diverged for onix-cockpit.ncl"
    assert ($cockpit_native.schema == "onix.cockpit.manifest.v1") "unexpected cockpit manifest schema"
    assert ($cockpit_native.version == 1) "unexpected cockpit manifest version"
    assert ($cockpit_native.mantle_ready == true) "cockpit manifest must be mantle_ready"
    assert (($cockpit_native.categories | length) == 7) $"expected 7 cockpit categories, got ($cockpit_native.categories | length)"
    let declared_action_count = ($cockpit_native.categories | each {|c| $c.actions | length } | math sum)
    assert ($declared_action_count == 52) $"expected 52 declared actions, got ($declared_action_count)"
    let theme_pick_action = (
      $cockpit_native.categories
      | each {|c| $c.actions }
      | flatten
      | where id == "appearance-theme-pick"
      | first
    )
    let all_live_packs = [
      "op-xy" "op-1-field" "braun-tp1" "e-ink-focus" "kanagawa" "tokyo-night"
      "onix-obsidian" "catppuccin-mocha" "gruvbox-dark" "nord" "rose-pine"
    ]
    for pack in $all_live_packs {
      assert ($pack in $theme_pick_action.keywords) $"appearance-theme-pick missing unified live pack keyword ($pack)"
    }

    # 2b. Validate Mantle-native zero-Nix desktop manifest (`modules/onix-desktop/onix-desktop.ncl`)
    #     and Lattice verification workflow (`workflows/onix-desktop-verify.ncl`), plus fail-closed
    #     Nushell `--ide-check` on all 3 scripts (`onix-menu.nu`, `onix-keys.nu`, `onix-theme.nu`).
    let desktop_manifest = (^nickel export --format json $env.ONIX_DESKTOP_NCL | from json)
    assert ($desktop_manifest.schema == "onix.desktop.mantle.v1") $"unexpected onix-desktop schema: ($desktop_manifest.schema)"
    assert ($desktop_manifest.zero_nix == true) "onix-desktop.ncl must declare zero_nix = true"
    assert ($desktop_manifest.themes.pack_count == 11) $"expected 11 unified packs in onix-desktop.ncl, got ($desktop_manifest.themes.pack_count)"
    assert ($desktop_manifest.cockpit.action_count == 52) $"expected 52 cockpit actions in onix-desktop.ncl, got ($desktop_manifest.cockpit.action_count)"
    assert (($desktop_manifest.checks | columns | length) == 6) $"expected 6 colocated checks in onix-desktop.ncl, got ($desktop_manifest.checks | columns | length)"

    let desktop_wf = (^nickel export --format json $env.ONIX_DESKTOP_WORKFLOW_NCL | from json)
    assert ($desktop_wf.meta.name == "onix-desktop-verify") $"unexpected workflow name: ($desktop_wf.meta.name)"
    assert (($desktop_wf.nodes | length) == 8) $"expected 8 nodes in onix-desktop-verify.ncl, got ($desktop_wf.nodes | length)"
    assert (($desktop_wf.edges | length) == 7) $"expected 7 edges in onix-desktop-verify.ncl, got ($desktop_wf.edges | length)"
    let merge_cfg = ($desktop_wf.configs | where kind == "merge" | first)
    assert ($merge_cfg.merge_policy == "all") $"expected merge_policy == 'all', got ($merge_cfg.merge_policy)"
    assert (($merge_cfg.merge_required_inputs | length) == 7) $"expected 7 merge inputs, got ($merge_cfg.merge_required_inputs | length)"

    for nu_script in [$env.ONIX_MENU_NU, $env.ONIX_KEYS_NU, $env.ONIX_THEME_NU] {
      assert ($nu_script | path exists) $"missing Nushell script: ($nu_script)"
      let chk = (^$env.NU_BIN --no-config-file --ide-check 10 $nu_script | complete)
      assert ($chk.exit_code == 0) $"nu --ide-check failed on ($nu_script): ($chk.stderr)"
      let rows = ($chk.stdout | lines | where {|l| ($l | str trim | is-not-empty) } | each {|l| $l | from json })
      assert (($rows | is-not-empty)) $"nu --ide-check returned empty NDJSON for ($nu_script)"
      let diags = ($rows | where type == "diagnostic")
      assert (($diags | is-empty)) $"nu --ide-check diagnostics in ($nu_script): ($diags | to json)"
    }

    def assert-nickel-rejects [label: string, expr: string, expected_err: string] {
      let res = ($expr | ^nickel export --format json | complete)
      assert ($res.exit_code != 0) $"negative Nickel test '($label)' unexpectedly succeeded"
      assert ($res.stderr | str contains $expected_err) $"negative Nickel test '($label)' failed with unexpected error: ($res.stderr)"
    }

    let ncl_lit = ($env.COCKPIT_NCL | to json)
    let dup_expr = (
      "(import " + $ncl_lit + ') & {
      categories | force = [
        {
          id = "cat-dup", label = "Dup", description = "Dup", icon = "x", capability = "system",
          actions = [
            { id = "dup-id", label = "A", description = "A", icon = "x", capability = "system", mode = "exec", command = ["echo", "1"] },
            { id = "dup-id", label = "B", description = "B", icon = "x", capability = "system", mode = "exec", command = ["echo", "2"] },
          ],
        },
      ],
    }'
    )
    assert-nickel-rejects "duplicate action id" $dup_expr "duplicate action id in CockpitManifest"

    let bad_builtin_expr = (
      "(import " + $ncl_lit + ') & {
      categories | force = [
        {
          id = "cat-bad-builtin", label = "Bad", description = "Bad", icon = "x", capability = "system",
          actions = [
            { id = "bad-builtin", label = "A", description = "A", icon = "x", capability = "system", mode = "builtin", builtin = "failed-units", command = ["echo"] },
          ],
        },
      ],
    }'
    )
    assert-nickel-rejects "builtin mode with non-empty command" $bad_builtin_expr "builtin mode must not define command argv"

    let bad_exec_expr = (
      "(import " + $ncl_lit + ') & {
      categories | force = [
        {
          id = "cat-bad-exec", label = "Bad", description = "Bad", icon = "x", capability = "system",
          actions = [
            { id = "bad-exec", label = "A", description = "A", icon = "x", capability = "system", mode = "exec", command = [] },
          ],
        },
      ],
    }'
    )
    assert-nickel-rejects "exec mode with empty command" $bad_exec_expr "exec mode requires non-empty command argv"

    # 3. Verify mock fuzzel (--only-match + unmatched "zzz" exits 0 cleanly), onix-theme toggle-mode dispatch,
    #    and Rio -e terminal wrapping in onix-menu.
    let sandbox_home = ($env.TMPDIR | path join "cockpit-home")
    let xdg_cfg = ($sandbox_home | path join ".config")
    let xdg_state = ($sandbox_home | path join ".local" "state")
    let xdg_cache = ($sandbox_home | path join ".cache")
    mkdir $xdg_cfg $xdg_state $xdg_cache

    let mock_fuzzel_dir = ($env.TMPDIR | path join "mock-fuzzel-bin")
    mkdir $mock_fuzzel_dir
    let mock_fuzzel = ($mock_fuzzel_dir | path join "fuzzel")
    let mock_fuzzel_body = [
      $"#!($env.NU_BIN) --no-config-file"
      'def --wrapped main [...args] {'
      '  if not ("--only-match" in $args) {'
      '    print -e "missing --only-match"'
      '    exit 99'
      '  }'
      '  print "zzz"'
      '}'
    ] | str join "\n"
    ($mock_fuzzel_body + "\n") | save --force $mock_fuzzel
    ^chmod +x $mock_fuzzel

    let path_with_mock_fuzzel = ([$mock_fuzzel_dir] | append $env.PATH)
    with-env { PATH: $path_with_mock_fuzzel, HOME: $sandbox_home, XDG_CONFIG_HOME: $xdg_cfg, XDG_STATE_HOME: $xdg_state } {
      let m_unmatched = (^$env.ONIX_MENU_BIN --host aspen3 | complete)
      assert ($m_unmatched.exit_code == 0) $"onix-menu crashed on unmatched fuzzel input: ($m_unmatched.stderr)"
      let k_unmatched = (^$env.ASPEN3_KEYS_BIN | complete)
      assert ($k_unmatched.exit_code == 0) $"onix-keys crashed on unmatched fuzzel input: ($k_unmatched.stderr)"
    }

    # Verify appearance-theme-toggle invokes `onix-theme toggle-mode` and terminal actions wrap Rio with `-e`.
    let mock_dispatch_dir = ($env.TMPDIR | path join "mock-dispatch-bin")
    mkdir $mock_dispatch_dir
    let theme_args_log = ($env.TMPDIR | path join "theme-toggle-args.json")
    let mock_theme = ($mock_dispatch_dir | path join "onix-theme")
    let mock_theme_body = [
      $"#!($env.NU_BIN) --no-config-file"
      'def --wrapped main [...args] {'
      ('  $args | to json | save --force ' + ($theme_args_log | to json))
      '}'
    ] | str join "\n"
    ($mock_theme_body + "\n") | save --force $mock_theme
    ^chmod +x $mock_theme

    let rio_args_log = ($env.TMPDIR | path join "rio-args.json")
    let mock_rio = ($mock_dispatch_dir | path join "rio")
    let mock_rio_body = [
      $"#!($env.NU_BIN) --no-config-file"
      'def --wrapped main [...args] {'
      ('  $args | to json | save --force ' + ($rio_args_log | to json))
      '}'
    ] | str join "\n"
    ($mock_rio_body + "\n") | save --force $mock_rio
    ^chmod +x $mock_rio

    let mock_btop = ($mock_dispatch_dir | path join "btop")
    $"#!($env.NU_BIN) --no-config-file\n" | save --force $mock_btop
    ^chmod +x $mock_btop

    let rio_test_manifest = ($env.TMPDIR | path join "rio-wrap-manifest.json")
    {
      schema: "onix.cockpit.manifest.v1"
      version: 1
      title: "Rio Wrap Test"
      prompt: "test> "
      mantle_ready: true
      categories: [
        {
          id: "test"
          label: "Test"
          description: "Rio wrap test"
          icon: "x"
          capability: "system"
          actions: [
            {
              id: "rio-btop"
              label: "Rio btop"
              description: "Verify rio receives -e"
              icon: "x"
              capability: "system"
              mode: "terminal"
              command: ["btop"]
              requires_bin: ["btop"]
            }
          ]
        }
      ]
    } | to json | save --force $rio_test_manifest

    with-env { PATH: ([$mock_dispatch_dir] | append $env.PATH), NIRI_SOCKET: "", DBUS_SESSION_BUS_ADDRESS: "" } {
      let toggle_res = (^$env.ONIX_MENU_BIN run appearance-theme-toggle --host aspen3 | complete)
      assert ($toggle_res.exit_code == 0) $"onix-menu theme-toggle failed: ($toggle_res.stderr)"
      for _ in 0..20 {
        if ($theme_args_log | path exists) { break }
        sleep 25ms
      }
      assert ($theme_args_log | path exists) "onix-menu appearance-theme-toggle did not invoke onix-theme"
      let got_theme_args = (open --raw $theme_args_log | from json)
      assert ($got_theme_args == ["toggle-mode"]) $"expected onix-theme ['toggle-mode'], got ($got_theme_args)"

      let rio_res = (
        with-env { ONIX_COCKPIT_MANIFEST: $rio_test_manifest, ONIX_MENU_TERMINAL: $mock_rio } {
          ^$env.ONIX_MENU_BIN run rio-btop | complete
        }
      )
      assert ($rio_res.exit_code == 0) $"onix-menu rio terminal action failed: ($rio_res.stderr)"
      for _ in 0..20 {
        if ($rio_args_log | path exists) { break }
        sleep 25ms
      }
      assert ($rio_args_log | path exists) "onix-menu terminal action did not invoke mock rio"
      let got_rio_args = (open --raw $rio_args_log | from json)
      assert (($got_rio_args | first) == "-e") $"expected rio wrapper to pass '-e', got ($got_rio_args)"
      assert (($got_rio_args | get 1 | path basename) == "onix-menu") $"expected rio wrapper to invoke onix-menu, got ($got_rio_args)"
      assert (($got_rio_args | skip 2) == ["run", "rio-btop", "--inline"]) $"expected rio wrapper trailing args ['run', 'rio-btop', '--inline'], got ($got_rio_args)"
    }

    # 4. Exercise onix-menu with realistic fake PATH capability gating, --live hardware badges,
    #    fail-closed `run`, and non-blocking `spawn-detached`.
    let menu_all = (^$env.ONIX_MENU_BIN list --json --all | from json)
    assert ($menu_all.schema == "onix.cockpit.manifest.v1") "onix-menu schema mismatch"
    assert (($menu_all.categories | length) == 7) $"onix-menu expected 7 categories, got ($menu_all.categories | length)"
    assert (($menu_all.actions | length) == 52) $"onix-menu --all expected 52 actions, got ($menu_all.actions | length)"

    let fake_aspen3_bin = ($env.TMPDIR | path join "fake-aspen3-bin")
    mkdir $fake_aspen3_bin
    for bin_name in [
      "mantle" "kiln-fleet" "lattice" "cairn" "swarm-news" "herdr-app" "rex-rune"
      "radicle-desktop" "onix-deploy" "systemctl" "journalctl" "noctalia" "git"
      "cloud-hypervisor" "molten" "c0sd" "gammastep" "wl-walls-ctl" "onix-osk"
      "powerprofilesctl" "onix-sketch-swarm" "bluetui" "impala" "pwvucontrol"
      "screenshot-region" "screenshot-screen-edit" "record-region" "record-stop"
    ] {
      let stub = ($fake_aspen3_bin | path join $bin_name)
      $"#!($env.NU_BIN) --no-config-file\n" | save --force $stub
      ^chmod +x $stub
    }

    # Provide deterministic mock hardware/flow probes for non-vacuous --live badge assertions.
    let mock_power = ($fake_aspen3_bin | path join "powerprofilesctl")
    let mock_power_body = [
      $"#!($env.NU_BIN) --no-config-file"
      'def --wrapped main [...args] {'
      '  if (($args | get -o 0 | default "") == "get") { print "performance" }'
      '}'
    ] | str join "\n"
    ($mock_power_body + "\n") | save --force $mock_power
    ^chmod +x $mock_power
    let mock_flow_state = ($env.TMPDIR | path join "mock-onix-flow-state.json")
    { active: true } | to json | save --force $mock_flow_state
    let mock_tablet_state = ($env.TMPDIR | path join "mock-tablet-state")
    "tablet\n" | save --force $mock_tablet_state

    with-env {
      PATH: ([$fake_aspen3_bin] | append $env.PATH)
      ONIX_FLOW_STATE: $mock_flow_state
      ONIX_TABLET_MODE_STATE: $mock_tablet_state
    } {
      let menu_aspen3 = (^$env.ONIX_MENU_BIN list --json --live --host aspen3 | from json)
      let aspen3_ids = ($menu_aspen3.actions | get id)
      assert (($aspen3_ids | length) >= 49) $"expected >=49 actions on aspen3 with full host PATH, got ($aspen3_ids | length)"
      assert (($menu_aspen3 | columns) | any {|c| $c == "live_badges" }) "onix-menu list --live --json must emit live_badges"
      assert ($menu_aspen3.live_badges.hw-power-profile == "performance") $"expected live_badges.hw-power-profile='performance', got ($menu_aspen3.live_badges.hw-power-profile)"
      assert ($menu_aspen3.live_badges.fleet-onix-flow == "shield:on") $"expected live_badges.fleet-onix-flow='shield:on', got ($menu_aspen3.live_badges.fleet-onix-flow)"
      assert ($menu_aspen3.live_badges.hw-tablet-osk | str starts-with "tablet") $"expected live_badges.hw-tablet-osk to start with 'tablet', got ($menu_aspen3.live_badges.hw-tablet-osk)"
      let power_act = ($menu_aspen3.actions | where id == "hw-power-profile" | first)
      assert ($power_act.label | str contains "[performance]") $"expected annotated power label, got ($power_act.label)"
      for required_id in [
        "mantle-search" "mantle-workflows" "fleet-live-picker" "project-worktree-launch"
        "fleet-kiln-claims" "system-deploy-dry-run" "vm-cloud-hypervisor"
        "vm-c0sd-status" "hw-egpu-status" "hw-egpu-rescan" "hw-tablet-osk"
        "hw-power-profile" "hw-sketch-to-swarm" "appearance-theme-pick"
        "capture-hub" "keybinds-cheatsheet"
      ] {
        assert ($required_id in $aspen3_ids) $"aspen3 with host PATH must expose ($required_id)"
      }
    }

    # Verify non-vacuous VM gating: systemctl alone must NOT expose cloud-hypervisor or c0sd.
    let fake_minimal_bin = ($env.TMPDIR | path join "fake-minimal-bin")
    mkdir $fake_minimal_bin
    let systemctl_stub = ($fake_minimal_bin | path join "systemctl")
    $"#!($env.NU_BIN) --no-config-file\n" | save --force $systemctl_stub
    ^chmod +x $systemctl_stub

    with-env { PATH: ([$fake_minimal_bin] | append $env.PATH) } {
      let menu_desktop = (^$env.ONIX_MENU_BIN list --json --host britton-desktop | from json)
      let desktop_ids = ($menu_desktop.actions | get id)
      assert ("system-failed-units" in $desktop_ids) "systemctl stub should expose system-failed-units"
      assert (not ("vm-cloud-hypervisor" in $desktop_ids)) "systemctl alone must NOT expose vm-cloud-hypervisor"
      assert (not ("vm-c0sd-status" in $desktop_ids)) "systemctl alone must NOT expose vm-c0sd-status"
      assert (not ("hw-egpu-status" in $desktop_ids)) "britton-desktop must gate out hw-egpu-status"
      assert (not ("hw-egpu-rescan" in $desktop_ids)) "britton-desktop must gate out hw-egpu-rescan"
    }

    # Verify `onix-menu run` fails closed on unavailable actions.
    let fail_closed = (^$env.ONIX_MENU_BIN run hw-egpu-status --host britton-desktop | complete)
    assert ($fail_closed.exit_code != 0) "onix-menu run must fail closed on unavailable action"
    assert ($fail_closed.stderr | str contains "unavailable") $"expected 'unavailable' error, got: ($fail_closed.stderr)"

    # Verify non-blocking spawn-detached (setsid -f path with sleep 2 returns in < 500ms).
    let sleep_manifest = ($env.TMPDIR | path join "sleep-manifest.json")
    {
      schema: "onix.cockpit.manifest.v1"
      version: 1
      title: "Spawn Test"
      prompt: "test> "
      mantle_ready: true
      categories: [
        {
          id: "test"
          label: "Test"
          description: "Spawn test"
          icon: "x"
          capability: "system"
          actions: [
            {
              id: "sleep-detached"
              label: "Sleep Detached"
              description: "Verify setsid does not block"
              icon: "x"
              capability: "system"
              mode: "exec"
              command: ["sleep", "2"]
              requires_bin: ["sleep"]
            }
          ]
        }
      ]
    } | to json | save --force $sleep_manifest

    let t0 = (date now)
    let spawn_res = (
      with-env { ONIX_COCKPIT_MANIFEST: $sleep_manifest, NIRI_SOCKET: "", DBUS_SESSION_BUS_ADDRESS: "" } {
        ^$env.ONIX_MENU_BIN run sleep-detached | complete
      }
    )
    let elapsed_ms = (((date now) - $t0) / 1ms)
    assert ($spawn_res.exit_code == 0) $"spawn-detached sleep test failed: ($spawn_res.stderr)"
    assert ($elapsed_ms < 500) $"spawn-detached blocked for ($elapsed_ms)ms \(expected <500ms\)"

    # 4b. Regression check for `onix-menu mantle-exec verify`: must pass `--store <dirname>` and `<basename>`
    #     (never raw full path) to both `store info` and `store verify`, keep full `$store_path` for `verify <bin>`
    #     and `sbom --lock`, and fail honestly on non-zero exit or vacuous `0 checked`.
    let mock_store_dir = ($env.TMPDIR | path join "mock-mantle-user-store")
    let mock_entry_name = "40f88b370240b22fb9a8855928ac3bf9-demo-pkg"
    let mock_store_path = ($mock_store_dir | path join $mock_entry_name)
    let mock_bin_dir = ($mock_store_path | path join "bin")
    let mock_bin_path = ($mock_bin_dir | path join "demo-bin")
    let mock_lock_path = ($mock_store_path | path join "Cargo.lock")
    mkdir $mock_bin_dir
    $"#!($env.NU_BIN) --no-config-file\n" | save --force $mock_bin_path
    ^chmod +x $mock_bin_path
    "version = 3\n" | save --force $mock_lock_path

    let mock_mantle_dir = ($env.TMPDIR | path join "mock-mantle-bin")
    mkdir $mock_mantle_dir
    let mock_mantle_log = ($env.TMPDIR | path join "mock-mantle-calls.jsonl")
    let mock_mantle = ($mock_mantle_dir | path join "mantle")
    let mock_mantle_body = [
      $"#!($env.NU_BIN) --no-config-file"
      'def --wrapped main [...args] {'
      ('  (($args | to json --raw) + "\n") | save --append ' + ($mock_mantle_log | to json))
      '  if (($args | length) >= 5) and (($args | get 0) == "--store") and (($args | get 2) == "store") and (($args | get 3) == "info") {'
      '    if (($env.MOCK_MANTLE_FAIL_INFO? | default "0") == "1") {'
      '      print -e $"error: no PathInfo matching ($args | get 4)"'
      '      exit 3'
      '    }'
      '    print $"store_path: ($args | get 4)"'
      '    return'
      '  }'
      '  if (($args | length) >= 5) and (($args | get 0) == "--store") and (($args | get 2) == "store") and (($args | get 3) == "verify") {'
      '    if (($env.MOCK_MANTLE_FAIL_VERIFY? | default "0") == "1") {'
      '      print -e "1 checked, 1 mismatches"'
      '      exit 1'
      '    }'
      '    if (($env.MOCK_MANTLE_ZERO_CHECKED? | default "0") == "1") {'
      '      print -e "0 checked, 0 mismatches"'
      '      return'
      '    }'
      '    print $"OK ($args | get 4)"'
      '    print -e "1 checked, 0 mismatches"'
      '    return'
      '  }'
      '  if (($args | length) >= 2) and (($args | first) == "verify") {'
      '    print $"[OK] ($args | get 1)"'
      '    return'
      '  }'
      '  if (($args | length) >= 1) and (($args | first) == "sbom") {'
      '    print "{\"bomFormat\":\"CycloneDX\"}"'
      '    return'
      '  }'
      '  print -e $"unexpected mock mantle args: ($args | to json --raw)"'
      '  exit 98'
      '}'
    ] | str join "\n"
    ($mock_mantle_body + "\n") | save --force $mock_mantle
    ^chmod +x $mock_mantle

    with-env { PATH: ([$mock_mantle_dir] | append $env.PATH) } {
      "" | save --force $mock_mantle_log
      let verify_ok = (^$env.ONIX_MENU_BIN mantle-exec verify demo-pkg $mock_store_path demo-bin | complete)
      assert ($verify_ok.exit_code == 0) $"onix-menu mantle-exec verify failed on valid mock store: ($verify_ok.stderr)"
      let verify_calls = (
        open --raw $mock_mantle_log
        | lines
        | where {|l| ($l | str trim) | is-not-empty }
        | each {|l| $l | from json }
      )
      assert (($verify_calls | length) == 4) $"expected 4 mock mantle calls, got ($verify_calls | length): ($verify_calls)"
      assert (($verify_calls | get 0) == ["--store", $mock_store_dir, "store", "info", $mock_entry_name]) $"store info args mismatch: ($verify_calls | get 0)"
      assert (not ($mock_store_path in ($verify_calls | get 0))) $"store info must not receive raw full store path: ($verify_calls | get 0)"
      assert (($verify_calls | get 1) == ["--store", $mock_store_dir, "store", "verify", $mock_entry_name]) $"store verify args mismatch: ($verify_calls | get 1)"
      assert (not ($mock_store_path in ($verify_calls | get 1))) $"store verify must not receive raw full store path: ($verify_calls | get 1)"
      assert (($verify_calls | get 2) == ["verify", $mock_bin_path]) $"binary provenance verify args mismatch: ($verify_calls | get 2)"
      assert (($verify_calls | get 3) == ["sbom", "--lock", $mock_lock_path, "--name", "demo-pkg"]) $"sbom args mismatch: ($verify_calls | get 3)"

      "" | save --force $mock_mantle_log
      let verify_zero = (
        with-env { MOCK_MANTLE_ZERO_CHECKED: "1" } {
          ^$env.ONIX_MENU_BIN mantle-exec verify demo-pkg $mock_store_path demo-bin | complete
        }
      )
      assert ($verify_zero.exit_code != 0) "onix-menu mantle-exec verify must fail when store verify checks 0 entries"
      assert ($verify_zero.stderr | str contains "checked 0 entries") $"expected 0-checked diagnostic on stderr, got: ($verify_zero.stderr)"

      "" | save --force $mock_mantle_log
      let verify_fail_info = (
        with-env { MOCK_MANTLE_FAIL_INFO: "1" } {
          ^$env.ONIX_MENU_BIN mantle-exec verify demo-pkg $mock_store_path demo-bin | complete
        }
      )
      assert ($verify_fail_info.exit_code == 3) $"expected exit 3 when store info fails, got ($verify_fail_info.exit_code)"

      "" | save --force $mock_mantle_log
      let verify_fail_sver = (
        with-env { MOCK_MANTLE_FAIL_VERIFY: "1" } {
          ^$env.ONIX_MENU_BIN mantle-exec verify demo-pkg $mock_store_path demo-bin | complete
        }
      )
      assert ($verify_fail_sver.exit_code == 1) $"expected exit 1 when store verify fails, got ($verify_fail_sver.exit_code)"
    }

    # 4c. Regression check for `onix-menu workflow-exec` and `fleet-exec lattice-query` (verifies
    #     required `<QUERY_NAME>` positional arg `"status"` and `--` leading-dash safety).
    let mock_exec_dir = ($env.TMPDIR | path join "mock-exec-bin")
    mkdir $mock_exec_dir
    let mock_wf_repo = ($env.TMPDIR | path join "mock-wf-repo")
    mkdir $mock_wf_repo
    let mock_wf_log = ($env.TMPDIR | path join "mock-wf-calls.jsonl")
    let mock_lattice_log = ($env.TMPDIR | path join "mock-lattice-calls.jsonl")

    let mock_wf_mantle = ($mock_exec_dir | path join "mantle")
    let mock_wf_mantle_body = [
      $"#!($env.NU_BIN) --no-config-file"
      'def --wrapped main [...args] {'
      ('  (($args | to json --raw) + "\n") | save --append ' + ($mock_wf_log | to json))
      '  print "{\"passed\":true}"'
      '}'
    ] | str join "\n"
    ($mock_wf_mantle_body + "\n") | save --force $mock_wf_mantle
    ^chmod +x $mock_wf_mantle

    let mock_lattice = ($mock_exec_dir | path join "lattice")
    let mock_lattice_body = [
      $"#!($env.NU_BIN) --no-config-file"
      'def --wrapped main [...args] {'
      ('  (($args | to json --raw) + "\n") | save --append ' + ($mock_lattice_log | to json))
      '  print "{\"status\":\"succeeded\"}"'
      '}'
    ] | str join "\n"
    ($mock_lattice_body + "\n") | save --force $mock_lattice
    ^chmod +x $mock_lattice

    with-env { PATH: ([$mock_exec_dir] | append $env.PATH) } {
      "" | save --force $mock_wf_log
      let wf_res = (^$env.ONIX_MENU_BIN workflow-exec -- check $mock_wf_repo onix-desktop-verify | complete)
      assert ($wf_res.exit_code == 0) $"onix-menu workflow-exec check failed: ($wf_res.stderr)"
      let wf_calls = (open --raw $mock_wf_log | lines | where {|l| ($l | str trim | is-not-empty) } | each {|l| $l | from json })
      assert (($wf_calls | first) == ["workflow", "check", "onix-desktop-verify", "--json"]) $"unexpected workflow-exec args: ($wf_calls)"

      "" | save --force $mock_lattice_log
      let lq_res = (^$env.ONIX_MENU_BIN fleet-exec -- lattice-query 42 status | complete)
      assert ($lq_res.exit_code == 0) $"onix-menu fleet-exec lattice-query failed: ($lq_res.stderr)"
      let lq_calls = (open --raw $mock_lattice_log | lines | where {|l| ($l | str trim | is-not-empty) } | each {|l| $l | from json })
      assert (($lq_calls | first) == ["runs", "query", "42", "status"]) $"expected lattice runs query 42 status, got ($lq_calls)"

      let bad_dash = (^$env.ONIX_MENU_BIN fleet-exec -- lattice-query --evil status | complete)
      assert ($bad_dash.exit_code == 2) $"expected exit 2 for leading-dash run id via --, got ($bad_dash.exit_code)"
    }

    # 5. Verify Noctalia fleet-cockpit plugin manifest + run `noctalia plugins lint`.
    let plugin_toml = (open --raw ($env.BRITTONR_PLUGIN_SOURCE | path join "fleet-cockpit" "plugin.toml"))
    assert (not ($plugin_toml =~ '@[A-Za-z0-9_-]+@')) "fleet-cockpit/plugin.toml contains unexpanded @placeholder@"
    for needle in ["fleet-cockpit-status", "onix-jump", "onix-deck", "onix-menu", "onix-theme", "onix-keys"] {
      assert ($plugin_toml | str contains $needle) $"fleet-cockpit/plugin.toml missing ($needle)"
    }
    assert ($plugin_toml | str contains $env.ONIX_THEME_BIN) "fleet-cockpit/plugin.toml must point at canonical onix-theme binary"
    let lint_res = (
      with-env { HOME: $sandbox_home, XDG_CONFIG_HOME: $xdg_cfg } {
        ^$env.NOCTALIA_BIN plugins lint ($env.BRITTONR_PLUGIN_SOURCE | path join "fleet-cockpit") | complete
      }
    )
    assert ($lint_res.exit_code == 0) $"noctalia plugins lint failed: ($lint_res.stdout) ($lint_res.stderr)"

    # 6. Extract and validate rendered Niri configs + EXACT set equality with host-effective onix-keys on BOTH hosts.
    def extract-niri-config [activation_file: string]: nothing -> string {
      let content = (open --raw $activation_file)
      let hits = ($content | parse -r '(?P<path>/nix/store/[^\s]+-niri-config\.kdl)')
      assert (($hits | length) > 0) $"could not extract niri-config.kdl path from ($activation_file)"
      $hits | first | get path
    }

    def check-host-niri-and-keys [host_label: string, config_path: string, keys_bin: string, expect_earwig: bool] {
      let keys_raw = (^$keys_bin --json)
      assert (not ($keys_raw =~ '@[A-Za-z0-9_-]+@')) $"($host_label): onix-keys --json contains unexpanded @placeholder@ token"
      let keys = ($keys_raw | from json)
      assert (($keys | length) > 100) $"($host_label): expected >100 keybindings from onix-keys, got ($keys | length)"

      let key_chords_raw = ($keys | get chord)
      let key_chords = ($key_chords_raw | uniq | sort)
      assert (($key_chords_raw | length) == ($key_chords | length)) $"($host_label): duplicate chord detected in onix-keys --json"

      let menu_bind = ($keys | where chord == "Mod+Alt+Space")
      assert (($menu_bind | length) == 1) $"($host_label): Mod+Alt+Space missing from onix-keys"
      assert (($menu_bind | first | get summary) | str contains "onix-menu") $"($host_label): Mod+Alt+Space must reference onix-menu"

      let keys_bind = ($keys | where chord == "Mod+Alt+Slash")
      assert (($keys_bind | length) == 1) $"($host_label): Mod+Alt+Slash missing from onix-keys"
      assert (($keys_bind | first | get summary) | str contains "onix-keys") $"($host_label): Mod+Alt+Slash must reference onix-keys"

      let theme_pick_bind = ($keys | where chord == "Mod+Shift+T")
      assert (($theme_pick_bind | length) == 1) $"($host_label): Mod+Shift+T missing from onix-keys"
      assert (($theme_pick_bind | first | get summary) | str contains "onix-theme pick") $"($host_label): Mod+Shift+T must reference onix-theme pick"

      let theme_toggle_bind = ($keys | where chord == "Mod+Alt+T")
      assert (($theme_toggle_bind | length) == 1) $"($host_label): Mod+Alt+T missing from onix-keys"
      assert (($theme_toggle_bind | first | get summary) | str contains "onix-theme toggle-mode") $"($host_label): Mod+Alt+T must reference onix-theme toggle-mode"

      let quake_bind = ($keys | where chord == "Mod+Grave")
      assert (($quake_bind | length) == 1) $"($host_label): Mod+Grave missing from onix-keys"
      assert (($quake_bind | first | get summary) | str contains "rex-quick-toggle") $"($host_label): Mod+Grave must reference rex-quick-toggle"

      for cont_chord in ["Mod+Alt+H", "Mod+Alt+P", "Mod+Alt+N", "Mod+Alt+V", "Mod+Alt+C"] {
        assert ($cont_chord in $key_chords) $"($host_label): Continuity chord ($cont_chord) missing from onix-keys"
      }

      if $expect_earwig {
        assert ("Mod+Control+Space" in $key_chords) $"($host_label): Earwig chord Mod+Control+Space missing"
        assert ("Mod+Control+Escape" in $key_chords) $"($host_label): Earwig chord Mod+Control+Escape missing"
      } else {
        assert (not ("Mod+Control+Space" in $key_chords)) $"($host_label): Earwig chord Mod+Control+Space must be absent"
        assert (not ("Mod+Control+Escape" in $key_chords)) $"($host_label): Earwig chord Mod+Control+Escape must be absent"
      }

      let text = (open --raw $config_path)
      assert ($text | str contains 'Mod+Alt+Space { spawn "onix-menu"; }') $"($host_label): missing onix-menu bind"
      assert ($text | str contains 'Mod+Alt+Slash { spawn "onix-keys"; }') $"($host_label): missing onix-keys bind"
      assert ($text | str contains 'Mod+Shift+T { spawn "onix-theme" "pick"; }') $"($host_label): missing Mod+Shift+T onix-theme pick bind"
      assert ($text | str contains 'Mod+Alt+T { spawn "onix-theme" "toggle-mode"; }') $"($host_label): missing Mod+Alt+T onix-theme toggle-mode bind"
      assert ($text | str contains 'Mod+Grave { spawn "rex-quick-toggle"; }') $"($host_label): missing Mod+Grave rex-quick-toggle bind"
      assert ($text | str contains 'include optional=true "./onix-theme.kdl"') $"($host_label): missing optional ./onix-theme.kdl include"

      mut in_binds = false
      mut rendered_chords = []
      for line in ($text | lines) {
        let trimmed = ($line | str trim)
        if $trimmed == "binds {" {
          $in_binds = true
          continue
        }
        if $in_binds {
          if $trimmed == "}" {
            $in_binds = false
            break
          }
          if ($trimmed | is-empty) or ($trimmed | str starts-with "//") {
            continue
          }
          let parsed = ($trimmed | parse -r '^(?P<chord>[A-Za-z0-9+_]+)\s+\{')
          if ($parsed | is-not-empty) {
            $rendered_chords = ($rendered_chords | append ($parsed | first | get chord))
          }
        }
      }

      let unique_rendered = ($rendered_chords | uniq | sort)
      assert (($rendered_chords | length) == ($unique_rendered | length)) $"($host_label): duplicate chord collision detected in rendered Niri config!"
      assert ($key_chords == $unique_rendered) $"($host_label): DRIFT between onix-keys ($key_chords | length) and rendered Niri KDL ($unique_rendered | length)!"

      # Validate with niri validate -c when ./onix-theme.kdl is absent AND populated.
      let val_dir = ($env.TMPDIR | path join $"niri-validate-($host_label)")
      mkdir $val_dir
      cp $config_path ($val_dir | path join "config.kdl")
      "" | save --force ($val_dir | path join "noctalia.kdl")
      let res_absent = (^$env.NIRI_BIN validate -c ($val_dir | path join "config.kdl") | complete)
      assert ($res_absent.exit_code == 0) $"($host_label): niri validate failed with absent onix-theme.kdl: ($res_absent.stderr)"

      cp $env.DEFAULT_NIRI_THEME_KDL ($val_dir | path join "onix-theme.kdl")
      let res_themed = (^$env.NIRI_BIN validate -c ($val_dir | path join "config.kdl") | complete)
      assert ($res_themed.exit_code == 0) $"($host_label): niri validate failed with default onix-theme.kdl: ($res_themed.stderr)"

      $unique_rendered | length
    }

    let aspen3_niri_cfg = (extract-niri-config $env.ASPEN3_NIRI_ACTIVATION)
    let desktop_niri_cfg = (extract-niri-config $env.DESKTOP_NIRI_ACTIVATION)
    let aspen3_chord_count = (check-host-niri-and-keys "aspen3" $aspen3_niri_cfg $env.ASPEN3_KEYS_BIN true)
    let desktop_chord_count = (check-host-niri-and-keys "britton-desktop" $desktop_niri_cfg $env.DESKTOP_KEYS_BIN false)

    # 7. Verify actionable onix-keys --execute <chord> --dry-run (spawn, niri-action, and safe copy-fallback).
    let plan_spawn = (^$env.ASPEN3_KEYS_BIN --execute "Mod+Alt+Space" --dry-run | from json)
    assert ($plan_spawn.dry_run == true) "onix-keys --execute --dry-run must report dry_run = true"
    assert ($plan_spawn.mode == "spawn") $"expected Mod+Alt+Space mode='spawn', got ($plan_spawn.mode)"
    assert (($plan_spawn.argv | first | path basename) == "onix-menu") $"expected Mod+Alt+Space argv head onix-menu, got ($plan_spawn.argv)"

    let plan_action = (^$env.ASPEN3_KEYS_BIN --execute "Mod+Q" --dry-run | from json)
    assert ($plan_action.mode == "niri-action") $"expected Mod+Q mode='niri-action', got ($plan_action.mode)"
    assert ($plan_action.argv == ["niri", "msg", "action", "close-window"]) $"unexpected Mod+Q argv: ($plan_action.argv)"

    let plan_resize = (^$env.ASPEN3_KEYS_BIN --execute "Mod+Minus" --dry-run | from json)
    assert ($plan_resize.mode == "niri-action") $"expected Mod+Minus resize mode='niri-action', got ($plan_resize.mode)"
    assert ($plan_resize.argv == ["niri", "msg", "action", "set-column-width", "--", "-10%"]) $"unexpected Mod+Minus resize argv: ($plan_resize.argv)"

    let fallback_kb_json = ($env.TMPDIR | path join "onix-keys-fallback-fixture.json")
    {
      windowManagement: [
        { key: "Mod+F1", spawn: ["sh", "-c", "echo unsafe"], comment: "Shell wrapped" }
        { key: "Mod+F2", raw: "Mod+F2 { do-something; }", comment: "Raw KDL" }
      ]
    } | to json | save --force $fallback_kb_json
    with-env { ONIX_NIRI_KEYBINDS_JSON: $fallback_kb_json } {
      let plan_sh = (^$env.ASPEN3_KEYS_BIN --execute "Mod+F1" --dry-run | from json)
      assert ($plan_sh.mode == "copy-fallback") $"sh -c binding must fall back to copy, got ($plan_sh.mode)"
      assert (($plan_sh.argv | is-empty)) $"sh -c copy-fallback must have empty argv, got ($plan_sh.argv)"
      let plan_raw = (^$env.ASPEN3_KEYS_BIN --execute "Mod+F2" --dry-run | from json)
      assert ($plan_raw.mode == "copy-fallback") $"raw binding must fall back to copy, got ($plan_raw.mode)"
      assert (($plan_raw.argv | is-empty)) $"raw copy-fallback must have empty argv, got ($plan_raw.argv)"
    }

    let summary = {
      status: "ok"
      themes_verified: ($expected_themes | length)
      cockpit_categories: ($menu_all.categories | length)
      cockpit_actions_declared: ($menu_all.actions | length)
      negative_nickel_tests: 3
      aspen3_chords_exact: $aspen3_chord_count
      desktop_chords_exact: $desktop_chord_count
      spawn_detached_elapsed_ms: $elapsed_ms
      chords: {
        menu: "Mod+Alt+Space"
        keys: "Mod+Alt+Slash"
        theme_pick: "Mod+Shift+T"
        theme_toggle: "Mod+Alt+T"
        quake: "Mod+Grave"
      }
    }
    $summary | to json | save --force $env.out
  '';
in
{
  checks = lib.optionalAttrs (system == "x86_64-linux") {
    onix-niri-cockpit =
      if failedAssertions != [ ] then
        throw "onix-niri-cockpit failed: ${failedNames}"
      else
        pkgs.runCommand "onix-niri-cockpit"
          {
            nativeBuildInputs = [
              pkgs.coreutils
              pkgs.fuzzel
              pkgs.nickel
              pkgs.nushell
              pkgs.util-linux
            ];
            LC_ALL = "C.UTF-8";
            NU_BIN = lib.getExe pkgs.nushell;
            NOCTALIA_BIN = lib.getExe aspen3Home.programs.noctalia.package;
            NIRI_BIN = lib.getExe niriPackage;
            THEMES_SOURCE_DIR = themesSourceDir;
            COCKPIT_NCL = cockpitNcl;
            ONIX_DESKTOP_NCL = onixDesktopNcl;
            ONIX_DESKTOP_WORKFLOW_NCL = onixDesktopWorkflowNcl;
            ONIX_MENU_NU = onixMenuNu;
            ONIX_KEYS_NU = onixKeysNu;
            ONIX_THEME_NU = onixThemeNu;
            COCKPIT_MANIFEST_JSON = aspen3Home.xdg.configFile."onix/cockpit-manifest.json".source;
            ONIX_THEME_BIN = lib.getExe aspen3Home.onix.theme.package;
            ONIX_MENU_BIN = lib.getExe aspen3Home.onix.cockpit.packages.onix-menu;
            ASPEN3_KEYS_BIN = lib.getExe aspen3Home.onix.cockpit.packages.onix-keys;
            DESKTOP_KEYS_BIN = lib.getExe desktopHome.onix.cockpit.packages.onix-keys;
            BRITTONR_PLUGIN_SOURCE = aspen3BrittonrPluginSource;
            ASPEN3_NIRI_ACTIVATION = aspen3NiriActivationFile;
            DESKTOP_NIRI_ACTIVATION = desktopNiriActivationFile;
            DEFAULT_NIRI_THEME_KDL = defaultNiriThemeKdl;
          }
          ''
            nu --no-config-file ${verifyScript}
          '';
  };
}
