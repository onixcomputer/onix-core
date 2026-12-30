# Pure-Nickel Content-Addressed Zero-Nixpkgs Package Recipes Foundation (`mantlepkgs`).
#
# Defines the typed `Tier1RecipeCatalog` (`schema = "onixos.mantlepkgs.tier1-recipes.v1"`)
# for the 12 core daily-driver CLI and Wayland desktop packages plus the 7 core
# Onix-owned native Rust/Nushell binaries (`mantle`, `onix`, `aspen-vault`,
# `onix-creds-agent`, `molten`, `kiln2`, `onixos-rescue`) targeted for
# `/mantle/store` native builds with ABI-isolated dependencies, `$ORIGIN` ELF
# relocatability, content-addressed early-cutoff hashing, and deterministic
# smoke-test verification — ZERO Nixpkgs, ZERO `/nix/store` hardcodes, ZERO
# floating branches, ZERO inline secrets.
let has_ctrl = fun s =>
  std.string.is_match "[\\x00-\\x1f\\x7f]" s
in
let has_ws = fun s =>
  std.string.is_match "\\s" s
in
let is_pkg_slug = fun v =>
  std.is_string v && std.string.is_match "^[a-z][a-z0-9_-]{0,63}$" v
in
let is_clean_version = fun v =>
  std.is_string v
  && std.string.length v > 0
  && std.string.length v <= 64
  && !(has_ctrl v)
  && !(has_ws v)
  && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._+-]*$" v
in
let is_blake3_hex = fun v =>
  std.is_string v && std.string.is_match "^[0-9a-f]{64}$" v
in
let is_sri_sha256 = fun v =>
  std.is_string v && std.string.is_match "^sha256-[A-Za-z0-9+/]{43}=$" v
in
let floating_refs = [
  "main",
  "master",
  "head",
  "latest",
  "nightly",
  "unstable",
  "develop",
  "dev",
  "canary",
  "trunk",
]
in
let is_pinned_rev = fun v =>
  std.is_string v
  && std.string.length v > 0
  && std.string.length v <= 128
  && !(has_ctrl v)
  && !(has_ws v)
  && !(std.string.contains ".." v)
  && !(std.array.elem (std.string.lowercase v) floating_refs)
  && (
    std.string.is_match "^[0-9a-f]{40}$" v
    || std.string.is_match "^v?[0-9]+\\.[0-9]+(\\.[0-9]+)?([._+-][A-Za-z0-9._-]+)?$" v
  )
in
let is_pinned_https_url = fun v =>
  std.is_string v
  && !(has_ctrl v)
  && !(has_ws v)
  && !(std.string.contains ".." v)
  && !(std.string.contains "/nix/store" v)
  && std.string.is_match "^https://[A-Za-z0-9._-]+(/[A-Za-z0-9._~:/?#\\[\\]@!$&'()*+,;=%-]+)+$" v
  && !(std.string.is_match "(?i)/(refs/heads/|main|master|head|latest|nightly)(/|\\.tar|\\.zip|$)" v)
in
let has_secret_marker = fun s =>
  std.is_string s
  && (
    std.string.contains "sk-live-" s
    || std.string.contains "sk-proj-" s
    || std.string.contains "sk-ant-" s
    || std.string.contains "-----BEGIN " s
    || std.string.contains "ghp_" s
    || std.string.contains "github_pat_" s
    || std.string.contains "AKIA" s
  )
in
let has_nix_store_ref = fun s =>
  std.is_string s && std.string.contains "/nix/store" s
in
let is_forbidden_dep = fun d =>
  let low = std.string.lowercase d in
  low == "nix"
  || low == "nix-store"
  || low == "nixpkgs"
  || std.string.is_match "^nix($|[-_])|[-_]nix$|^nixpkgs($|[-_])" low
in
let is_clean_dep = fun d =>
  std.is_string d
  && std.string.is_match "^[a-z][a-z0-9_+-]{0,63}$" d
  && !(is_forbidden_dep d)
in
let is_forbidden_env_key = fun k =>
  std.array.elem
    k
    [
      "LD_PRELOAD",
      "LD_LIBRARY_PATH",
      "IFS",
      "BASH_ENV",
      "ENV",
      "PROMPT_COMMAND",
      "CREDENTIALS_DIRECTORY",
    ]
  || std.string.is_match "^DYLD_" k
  || std.string.is_match "^ASPEN_VAULT_IROH_" k
in
let is_forbidden_shell_bin = fun tok =>
  let base = std.array.last (std.string.split "/" tok) in
  std.string.is_match "(?i)^(sh|bash|dash|zsh|ash|ksh|csh|tcsh|busybox|toybox|python([0-9.]*)|nix|nix-store)$" base
in
let is_clean_bin_name = fun b =>
  std.is_string b
  && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$" b
  && !(std.string.contains ".." b)
  && !(is_forbidden_shell_bin b)
in
let is_clean_flag_or_arg = fun s =>
  std.is_string s
  && std.string.length s > 0
  && std.string.length s <= 512
  && !(has_ctrl s)
  && !(has_nix_store_ref s)
  && !(has_secret_marker s)
  && !(std.string.contains "$(" s)
  && !(std.string.contains "`" s)
in
let valid_categories = [
  "editor",
  "shell",
  "prompt",
  "launcher",
  "monitor",
  "vcs",
  "search",
  "cli",
  "compositor",
  "onix-core",
  "security",
  "storage",
  "orchestration",
  "rescue",
]
in
let valid_build_systems = [
  "cargo",
  "meson",
  "cmake",
  "go",
]
in
let required_tier1_packages = [
  "helix",
  "nushell",
  "starship",
  "fuzzel",
  "btop",
  "jujutsu",
  "gh",
  "ripgrep",
  "fd",
  "bat",
  "eza",
  "niri",
]
in
let required_onix_core_packages = [
  "mantle",
  "onix",
  "aspen-vault",
  "onix-creds-agent",
  "molten",
  "kiln2",
  "onixos-rescue",
]
in

let _validate_recipe_impl = fun key r =>
  if !(is_pkg_slug key) then
    ["recipe key '%{key}' must match ^[a-z][a-z0-9_-]{0,63}$"]
  else if !(std.is_record r) then
    ["recipe '%{key}' must be a record"]
  else
    let name_errs =
      if !(std.record.has_field "name" r) || r.name != key then
        ["recipe '%{key}': name must equal key '%{key}'"]
      else
        []
    in
    let version_errs =
      if !(std.record.has_field "version" r) || !(is_clean_version r.version) then
        ["recipe '%{key}': invalid version"]
      else
        []
    in
    let cat_errs =
      if !(std.record.has_field "category" r) || !(std.is_string r.category) || !(std.array.elem r.category valid_categories) then
        ["recipe '%{key}': invalid category"]
      else
        []
    in
    let source_errs =
      if !(std.record.has_field "source" r) || !(std.is_record r.source) then
        ["recipe '%{key}': missing source record"]
      else
        let s = r.source in
        (
          if !(std.record.has_field "url" s) || !(is_pinned_https_url s.url) || has_secret_marker s.url then
            ["recipe '%{key}': source.url must be a pinned https:// URL without /nix/store, floating branches, or secrets"]
          else
            []
        )
        @ (
          if !(std.record.has_field "rev" s) || !(is_pinned_rev s.rev) then
            ["recipe '%{key}': source.rev must be a pinned tag or 40-hex commit (floating refs forbidden)"]
          else
            []
        )
        @ (
          if !(std.record.has_field "blake3" s) || !(is_blake3_hex s.blake3) then
            ["recipe '%{key}': source.blake3 must be 64 lowercase hex chars"]
          else
            []
        )
        @ (
          if !(std.record.has_field "sha256" s) || !(is_sri_sha256 s.sha256) then
            ["recipe '%{key}': source.sha256 must be valid SRI sha256-<43-b64>="]
          else
            []
        )
    in
    let build_errs =
      if !(std.record.has_field "build" r) || !(std.is_record r.build) then
        ["recipe '%{key}': missing build record"]
      else
        let b = r.build in
        (
          if !(std.record.has_field "system" b) || !(std.is_string b.system) || !(std.array.elem b.system valid_build_systems) then
            ["recipe '%{key}': build.system must be one of cargo, meson, cmake, go"]
          else
            []
        )
        @ (
          if !(std.record.has_field "flags" b) || !(std.is_array b.flags) then
            ["recipe '%{key}': build.flags must be an array"]
          else if !(std.array.all is_clean_flag_or_arg b.flags) then
            ["recipe '%{key}': build.flags contains /nix/store, secret marker, or unsafe shell syntax"]
          else
            []
        )
        @ (
          if !(std.record.has_field "env" b) || !(std.is_record b.env) then
            ["recipe '%{key}': build.env must be a record"]
          else
            std.record.to_array b.env
            |> std.array.flat_map (fun e =>
              if !(std.string.is_match "^[A-Za-z_][A-Za-z0-9_]*$" e.field) then
                ["recipe '%{key}': invalid build.env key '%{e.field}'"]
              else if is_forbidden_env_key e.field then
                ["recipe '%{key}': forbidden build.env var '%{e.field}'"]
              else if !(std.is_string e.value) || has_ctrl e.value || has_nix_store_ref e.value || has_secret_marker e.value then
                ["recipe '%{key}': build.env.'%{e.field}' contains /nix/store, control char, or secret leak"]
              else
                []
            )
        )
        @ (
          if !(std.record.has_field "output_bins" b)
          || !(std.is_array b.output_bins)
          || std.array.length b.output_bins == 0
          || !(std.array.all is_clean_bin_name b.output_bins) then
            ["recipe '%{key}': build.output_bins must be a non-empty array of clean non-shell executable names"]
          else
            []
        )
    in
    let abi_errs =
      if !(std.record.has_field "abi" r) || !(std.is_record r.abi) then
        ["recipe '%{key}': missing abi record"]
      else
        let a = r.abi in
        (
          if !(std.record.has_field "isolated" a) || a.isolated != true then
            ["recipe '%{key}': abi.isolated must be true"]
          else
            []
        )
        @ (
          if !(std.record.has_field "rpath_mode" a) || a.rpath_mode != "origin" then
            ["recipe '%{key}': abi.rpath_mode must be 'origin'"]
          else
            []
        )
        @ (
          if !(std.record.has_field "early_cutoff_hash_scope" a) || a.early_cutoff_hash_scope != "public_abi" then
            ["recipe '%{key}': abi.early_cutoff_hash_scope must be 'public_abi'"]
          else
            []
        )
        @ (
          if !(std.record.has_field "build_deps" a) || !(std.is_array a.build_deps) || !(std.array.all is_clean_dep a.build_deps) then
            ["recipe '%{key}': abi.build_deps must contain valid zero-Nix package slugs"]
          else
            []
        )
        @ (
          if !(std.record.has_field "runtime_deps" a) || !(std.is_array a.runtime_deps) || !(std.array.all is_clean_dep a.runtime_deps) then
            ["recipe '%{key}': abi.runtime_deps must contain valid zero-Nix package slugs"]
          else
            []
        )
    in
    let smoke_errs =
      if !(std.record.has_field "smoke_test" r) || !(std.is_record r.smoke_test) then
        ["recipe '%{key}': missing smoke_test record"]
      else
        let st = r.smoke_test in
        if !(std.record.has_field "argv" st) || !(std.is_array st.argv) || std.array.length st.argv == 0 then
          ["recipe '%{key}': smoke_test.argv must be a non-empty array"]
        else if !(std.array.all is_clean_flag_or_arg st.argv) then
          ["recipe '%{key}': smoke_test.argv contains /nix/store, secret leak, or unsafe token"]
        else if is_forbidden_shell_bin (std.array.first st.argv) then
          ["recipe '%{key}': smoke_test.argv must not invoke shell/python/nix"]
        else if std.record.has_field "build" r
        && std.is_record r.build
        && std.record.has_field "output_bins" r.build
        && std.is_array r.build.output_bins
        && !(std.array.elem (std.array.first st.argv) r.build.output_bins) then
          ["recipe '%{key}': smoke_test.argv[0] must match one of build.output_bins"]
        else if !(std.record.has_field "expect_exit" st) || st.expect_exit != 0 then
          ["recipe '%{key}': smoke_test.expect_exit must be 0"]
        else
          []
    in
    name_errs @ version_errs @ cat_errs @ source_errs @ build_errs @ abi_errs @ smoke_errs
in

let _validate_catalog_impl = fun c =>
  if !(std.is_record c) then
    'Error { message = "Tier1RecipeCatalog: expected a record" }
  else if !(std.record.has_field "schema" c) || c.schema != "onixos.mantlepkgs.tier1-recipes.v1" then
    'Error { message = "Tier1RecipeCatalog: schema must be 'onixos.mantlepkgs.tier1-recipes.v1'" }
  else if !(std.record.has_field "version" c) || c.version != 1 then
    'Error { message = "Tier1RecipeCatalog: version must be integer 1" }
  else if !(std.record.has_field "target_store_prefix" c) || c.target_store_prefix != "/mantle/store" then
    'Error { message = "Tier1RecipeCatalog: target_store_prefix must be '/mantle/store' (/nix/store forbidden)" }
  else if !(std.record.has_field "recipes" c) || !(std.is_record c.recipes) then
    'Error { message = "Tier1RecipeCatalog: recipes must be a record" }
  else
    let missing_required =
      (
        required_tier1_packages
        |> std.array.filter (fun req => !(std.record.has_field req c.recipes))
        |> std.array.map (fun req => "Tier1RecipeCatalog: missing required Tier-1 recipe '%{req}'")
      )
      @ (
        required_onix_core_packages
        |> std.array.filter (fun req => !(std.record.has_field req c.recipes))
        |> std.array.map (fun req => "Tier1RecipeCatalog: missing required Onix-core recipe '%{req}'")
      )
    in
    let per_recipe_errs =
      std.record.to_array c.recipes
      |> std.array.flat_map (fun e => _validate_recipe_impl e.field e.value)
    in
    let all_errs = missing_required @ per_recipe_errs in
    if std.array.length all_errs > 0 then
      'Error { message = std.string.join "; " all_errs }
    else
      'Ok
in
let Tier1RecipeCatalog = std.contract.from_validator _validate_catalog_impl in

let catalog_data =
  {
    schema = "onixos.mantlepkgs.tier1-recipes.v1",
    version = 1,
    target_store_prefix = "/mantle/store",
    recipes = {
      helix = {
        name = "helix",
        version = "25.07.1",
        category = "editor",
        source = {
          url = "https://github.com/helix-editor/helix/releases/download/25.07.1/helix-25.07.1-source.tar.xz",
          rev = "25.07.1",
          blake3 = "3b8f64d4b92c7a3b149751d5b49b6c5c2614b9e56280d7e39c73d68b7a5e4f11",
          sha256 = "sha256-M49k1LkselsUl1HVtJtsXCYUueVigNfjnHPWi3peTxE=",
        },
        build = {
          system = "cargo",
          flags = ["--release", "--locked", "-p", "helix-term"],
          env = {
            HELIX_DISABLE_AUTO_GRAMMAR_BUILD = "1",
          },
          output_bins = ["hx"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["rustc", "cargo", "lld"],
          runtime_deps = ["glibc"],
        },
        smoke_test = {
          argv = ["hx", "--version"],
          expect_exit = 0,
        },
      },

      nushell = {
        name = "nushell",
        version = "0.116.1",
        category = "shell",
        source = {
          url = "https://github.com/nushell/nushell/archive/refs/tags/0.116.1.tar.gz",
          rev = "0.116.1",
          blake3 = "10948c195387fc3f223f92a8a94eaa185dfea40627e802e528ab8eba071f1055",
          sha256 = "sha256-USDUTEq3KHM/qhm5aqlVHbuas755mKqS63giq6BdBA8=",
        },
        build = {
          system = "cargo",
          flags = ["--release", "--locked", "--workspace", "--bin", "nu"],
          env = {
            CARGO_PROFILE_RELEASE_LTO = "thin",
          },
          output_bins = ["nu"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["rustc", "cargo", "pkg-config", "openssl-dev"],
          runtime_deps = ["glibc", "openssl", "zlib"],
        },
        smoke_test = {
          argv = ["nu", "--version"],
          expect_exit = 0,
        },
      },

      starship = {
        name = "starship",
        version = "1.23.0",
        category = "prompt",
        source = {
          url = "https://github.com/starship/starship/archive/refs/tags/v1.23.0.tar.gz",
          rev = "v1.23.0",
          blake3 = "6a21e7b849c54f93a8f4c125e0e3d97268e4d82e39a4b71625f2d11a8493c210",
          sha256 = "sha256-aiHnuEnFT5Oo9MEl4OPZcmjk2C45pLcWJfLRGoSTwhA=",
        },
        build = {
          system = "cargo",
          flags = ["--release", "--locked"],
          env = {
            CARGO_PROFILE_RELEASE_LTO = "thin",
          },
          output_bins = ["starship"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["rustc", "cargo", "cmake", "pkg-config"],
          runtime_deps = ["glibc"],
        },
        smoke_test = {
          argv = ["starship", "--version"],
          expect_exit = 0,
        },
      },

      fuzzel = {
        name = "fuzzel",
        version = "1.12.0",
        category = "launcher",
        source = {
          url = "https://codeberg.org/dnkl/fuzzel/archive/1.12.0.tar.gz",
          rev = "1.12.0",
          blake3 = "9d4c2a17f83e5401b27a6e8853c7f1940e6b2a3c8d4f1729e5a6b3c8d0f12468",
          sha256 = "sha256-nUwqF/g+VAGyem6IU8fxlA5rKjyNTxcp5aazyNDxJGg=",
        },
        build = {
          system = "meson",
          flags = ["--buildtype=release", "-Denable-cairo=enabled", "-Dpng-backend=libpng", "-Dsvg-backend=librsvg"],
          env = {
            MESON_FORCE_BACKTRACE = "1",
          },
          output_bins = ["fuzzel"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["meson", "ninja", "pkg-config", "wayland-scanner", "wayland-protocols", "scdoc"],
          runtime_deps = ["glibc", "wayland", "libxkbcommon", "pixman", "fcft", "cairo", "libpng"],
        },
        smoke_test = {
          argv = ["fuzzel", "--version"],
          expect_exit = 0,
        },
      },

      btop = {
        name = "btop",
        version = "1.4.8",
        category = "monitor",
        source = {
          url = "https://github.com/aristocratos/btop/archive/refs/tags/v1.4.8.tar.gz",
          rev = "v1.4.8",
          blake3 = "1c551794814ea222470d8dcd5faae459a5daf5b11fcdde0680b902b377a3575f",
          sha256 = "sha256-rIQDl4u1h3eSyklI+OmcebBx87XQuseOd1q2YJ0KU78=",
        },
        build = {
          system = "cmake",
          flags = ["-DCMAKE_BUILD_TYPE=Release", "-DBTOP_LTO=ON", "-DBTOP_GPU=ON"],
          env = {
            CMAKE_GENERATOR = "Ninja",
          },
          output_bins = ["btop"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["cmake", "ninja", "gcc"],
          runtime_deps = ["glibc", "libstdc++"],
        },
        smoke_test = {
          argv = ["btop", "--version"],
          expect_exit = 0,
        },
      },

      jujutsu = {
        name = "jujutsu",
        version = "0.30.0",
        category = "vcs",
        source = {
          url = "https://github.com/jj-vcs/jj/archive/refs/tags/v0.30.0.tar.gz",
          rev = "v0.30.0",
          blake3 = "7e41a9c283b5f0164d29a8c3e7f6b12095a4c8d1f3e2b7064a8c5d9e1f2a3b44",
          sha256 = "sha256-fkGpwoO18BZNKajD5/axIJWkyNHz4rcGSoxdnh8qO0Q=",
        },
        build = {
          system = "cargo",
          flags = ["--release", "--locked", "-p", "jj-cli", "--bin", "jj"],
          env = {
            CARGO_PROFILE_RELEASE_LTO = "thin",
          },
          output_bins = ["jj"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["rustc", "cargo", "pkg-config"],
          runtime_deps = ["glibc", "openssl"],
        },
        smoke_test = {
          argv = ["jj", "--version"],
          expect_exit = 0,
        },
      },

      gh = {
        name = "gh",
        version = "2.103.3",
        category = "vcs",
        source = {
          url = "https://github.com/cli/cli/archive/refs/tags/v2.103.3.tar.gz",
          rev = "v2.103.3",
          blake3 = "16e657ab21a3caefe2a0cd8f701752628cacaac2d819b5053ee2a5b91a57c665",
          sha256 = "sha256-9M1XfD8KWCFl20auPfhH7xwvxAM3Xc2YpSXOlM+OswE=",
        },
        build = {
          system = "go",
          flags = ["-trimpath", "-mod=readonly", "-o", "bin/gh", "./cmd/gh"],
          env = {
            CGO_ENABLED = "0",
            GOFLAGS = "-buildvcs=false",
          },
          output_bins = ["gh"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["go"],
          runtime_deps = ["ca-certificates"],
        },
        smoke_test = {
          argv = ["gh", "--version"],
          expect_exit = 0,
        },
      },

      ripgrep = {
        name = "ripgrep",
        version = "14.1.1",
        category = "search",
        source = {
          url = "https://github.com/BurntSushi/ripgrep/archive/refs/tags/14.1.1.tar.gz",
          rev = "14.1.1",
          blake3 = "4c82d1f79a3e605b8f12c4e9a7b3d50162f8a9c4e1b7d30582a6c9f4e1b8d230",
          sha256 = "sha256-TILR95o+YFuPEsTpp7PVAWL4qcTht9MFgqbJ9OG40jA=",
        },
        build = {
          system = "cargo",
          flags = ["--release", "--locked", "--features", "pcre2"],
          env = {
            CARGO_PROFILE_RELEASE_LTO = "thin",
          },
          output_bins = ["rg"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["rustc", "cargo", "pkg-config"],
          runtime_deps = ["glibc", "pcre2"],
        },
        smoke_test = {
          argv = ["rg", "--version"],
          expect_exit = 0,
        },
      },

      fd = {
        name = "fd",
        version = "10.2.0",
        category = "search",
        source = {
          url = "https://github.com/sharkdp/fd/archive/refs/tags/v10.2.0.tar.gz",
          rev = "v10.2.0",
          blake3 = "5b93e2a8c14d7f0629a4b8c3e7d5f10283a6c9e4b1d7f20594a8c3e6b1d9f042",
          sha256 = "sha256-W5PiqMFNfwYppLjD59XxAoOmyeSx1/IFlKjD5rHZ8EI=",
        },
        build = {
          system = "cargo",
          flags = ["--release", "--locked"],
          env = {
            CARGO_PROFILE_RELEASE_LTO = "thin",
          },
          output_bins = ["fd"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["rustc", "cargo"],
          runtime_deps = ["glibc"],
        },
        smoke_test = {
          argv = ["fd", "--version"],
          expect_exit = 0,
        },
      },

      bat = {
        name = "bat",
        version = "0.25.0",
        category = "cli",
        source = {
          url = "https://github.com/sharkdp/bat/archive/refs/tags/v0.25.0.tar.gz",
          rev = "v0.25.0",
          blake3 = "8a14c7e2f93b5061d4a8e2c7f3b9a10562d8e4c7a9f1b30584d2e6c9a1f7b351",
          sha256 = "sha256-ihTH4vk7UGHUqOLH87mhBWLY5Mep8bMFhNLmyaH3s1E=",
        },
        build = {
          system = "cargo",
          flags = ["--release", "--locked"],
          env = {
            CARGO_PROFILE_RELEASE_LTO = "thin",
          },
          output_bins = ["bat"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["rustc", "cargo", "pkg-config"],
          runtime_deps = ["glibc", "oniguruma", "libgit2", "zlib"],
        },
        smoke_test = {
          argv = ["bat", "--version"],
          expect_exit = 0,
        },
      },

      eza = {
        name = "eza",
        version = "0.21.3",
        category = "cli",
        source = {
          url = "https://github.com/eza-community/eza/archive/refs/tags/v0.21.3.tar.gz",
          rev = "v0.21.3",
          blake3 = "2f74b8d1e95a3c0648b2d7f1a9c5e30861b4d9f2a7c3e50819b6d4f2a8c1e360",
          sha256 = "sha256-L3S40elaPAZIsgfxqcXjCGGr2fKnw+UIGbbU8qjB42A=",
        },
        build = {
          system = "cargo",
          flags = ["--release", "--locked"],
          env = {
            CARGO_PROFILE_RELEASE_LTO = "thin",
          },
          output_bins = ["eza"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["rustc", "cargo", "pkg-config"],
          runtime_deps = ["glibc", "libgit2"],
        },
        smoke_test = {
          argv = ["eza", "--version"],
          expect_exit = 0,
        },
      },

      niri = {
        name = "niri",
        version = "25.05-7f81a7f",
        category = "compositor",
        source = {
          url = "https://github.com/YaLTeR/niri/archive/7f81a7f77b0e93464645232bd15ba2dc43ca3782.tar.gz",
          rev = "7f81a7f77b0e93464645232bd15ba2dc43ca3782",
          blake3 = "fb5f3de062d6b58c93d310775528b67b788c1d309cd1ac90f1cdee3cb66c7bf4",
          sha256 = "sha256-XzW5QZj1lOhZu/vy237/H41d31sCspgBjj+3V4fyQoA=",
        },
        build = {
          system = "cargo",
          flags = ["--release", "--locked"],
          env = {
            CARGO_PROFILE_RELEASE_LTO = "thin",
          },
          output_bins = ["niri"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["rustc", "cargo", "pkg-config"],
          runtime_deps = [
            "glibc",
            "libudev",
            "libinput",
            "libxkbcommon",
            "libseat",
            "mesa",
            "pango",
            "pipewire",
            "wayland",
          ],
        },
        smoke_test = {
          argv = ["niri", "--version"],
          expect_exit = 0,
        },
      },

      mantle = {
        name = "mantle",
        version = "0.1.0-be3d029ea",
        category = "onix-core",
        source = {
          url = "https://github.com/OnixResearch/mantle/archive/be3d029ea67ff836024ba74c297c92d924c6ee18.tar.gz",
          rev = "be3d029ea67ff836024ba74c297c92d924c6ee18",
          blake3 = "8c7aba5be49aee20bf4458eab79a151fd0c56bfc554b51ea8500d2d3c36572ec",
          sha256 = "sha256-0TLeQIV9LbbVU0v/uqKYdwR7JZAjJx83R9jVtoTmIB4=",
        },
        build = {
          system = "cargo",
          flags = ["--release", "--locked", "--bin", "mantle"],
          env = {
            CARGO_PROFILE_RELEASE_LTO = "thin",
            CARGO_INCREMENTAL = "0",
          },
          output_bins = ["mantle"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["rustc", "cargo", "lld", "pkg-config"],
          runtime_deps = ["glibc", "ca-certificates"],
        },
        smoke_test = {
          argv = ["mantle", "--version"],
          expect_exit = 0,
        },
      },

      onix = {
        name = "onix",
        version = "0.1.0-ff52c032",
        category = "onix-core",
        source = {
          url = "https://github.com/onixcomputer/OnixOS/archive/ff52c03208db25cbaafd467809425773a2b91abf.tar.gz",
          rev = "ff52c03208db25cbaafd467809425773a2b91abf",
          blake3 = "81921f2aee6ba651687c7cd62d74068abe4a55143aed2348b27ae33e799e6a68",
          sha256 = "sha256-iWrmQj6mFY9C9aRKUcseS0kWMujvBW8724/XSdg4sng=",
        },
        build = {
          system = "cargo",
          flags = ["--release", "--locked", "--manifest-path", "cli/Cargo.toml", "--bin", "onix"],
          env = {
            CARGO_PROFILE_RELEASE_LTO = "thin",
            CARGO_INCREMENTAL = "0",
          },
          output_bins = ["onix"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["rustc", "cargo", "lld", "pkg-config"],
          runtime_deps = ["glibc", "ca-certificates"],
        },
        smoke_test = {
          argv = ["onix", "--version"],
          expect_exit = 0,
        },
      },

      aspen-vault = {
        name = "aspen-vault",
        version = "0.1.0-ad3d7e728",
        category = "security",
        source = {
          url = "https://github.com/OnixResearch/aspen/archive/ad3d7e7282850ced7496cafb0fdddcc8253bb1a0.tar.gz",
          rev = "ad3d7e7282850ced7496cafb0fdddcc8253bb1a0",
          blake3 = "ca8ada2ac6493fb8e7c4f4abb14cd5bae72861f8c44b7af7a4b02152be76bc04",
          sha256 = "sha256-1VRG5Xh3FZW6IsZSwPiKaX2IofW6m+CZbUHUxWHGBXg=",
        },
        build = {
          system = "cargo",
          flags = ["--release", "--locked", "-p", "aspen-vault", "--bin", "aspen-vault"],
          env = {
            CARGO_PROFILE_RELEASE_LTO = "thin",
            CARGO_INCREMENTAL = "0",
          },
          output_bins = ["aspen-vault"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["rustc", "cargo", "lld", "pkg-config"],
          runtime_deps = ["glibc", "ca-certificates"],
        },
        smoke_test = {
          argv = ["aspen-vault", "--version"],
          expect_exit = 0,
        },
      },

      onix-creds-agent = {
        name = "onix-creds-agent",
        version = "0.1.0-4e94069b",
        category = "security",
        source = {
          url = "https://github.com/onixcomputer/OnixOS/archive/4e94069b3b0007a4132472597effa68fd6da717c.tar.gz",
          rev = "4e94069b3b0007a4132472597effa68fd6da717c",
          blake3 = "7b8de1fb9d6dd73e68c4ab85c5b882ccb22e7e3bb9de11f506f40fdf71c82b3c",
          sha256 = "sha256-Qdx0nP5fKkCqTWi2bm4pkTZJzrwi3hMr120dy00lGns=",
        },
        build = {
          system = "cargo",
          flags = ["--release", "--locked", "-p", "onix-creds-agent", "--bin", "onix-creds-agent"],
          env = {
            CARGO_PROFILE_RELEASE_LTO = "thin",
            CARGO_INCREMENTAL = "0",
          },
          output_bins = ["onix-creds-agent"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["rustc", "cargo", "lld", "pkg-config"],
          runtime_deps = ["glibc", "ca-certificates"],
        },
        smoke_test = {
          argv = ["onix-creds-agent", "--version"],
          expect_exit = 0,
        },
      },

      molten = {
        name = "molten",
        version = "0.1.0-765772f24",
        category = "storage",
        source = {
          url = "https://github.com/OnixResearch/aspen/archive/765772f244e62ec885274e38a6f7d9229b82dfc0.tar.gz",
          rev = "765772f244e62ec885274e38a6f7d9229b82dfc0",
          blake3 = "eb98aefd6f8cda522603c452de3a12e95847354f03e7ef17c90f0a27ec862c95",
          sha256 = "sha256-DSitKjoAVRT/kAezad0AgNl/nrHkQAMIETpFhnYmSCA=",
        },
        build = {
          system = "cargo",
          flags = ["--release", "--locked", "-p", "molten-cli", "--bin", "molten"],
          env = {
            CARGO_PROFILE_RELEASE_LTO = "thin",
            CARGO_INCREMENTAL = "0",
          },
          output_bins = ["molten"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["rustc", "cargo", "lld", "pkg-config"],
          runtime_deps = ["glibc", "ca-certificates"],
        },
        smoke_test = {
          argv = ["molten", "--version"],
          expect_exit = 0,
        },
      },

      kiln2 = {
        name = "kiln2",
        version = "0.2.0-e00ba717",
        category = "orchestration",
        source = {
          url = "https://github.com/OnixResearch/kiln2/archive/e00ba7179507cd0181ab72841f4aa74728e85423.tar.gz",
          rev = "e00ba7179507cd0181ab72841f4aa74728e85423",
          blake3 = "e23464e985c66f0d6486ce5a630a7da43a574ec530496b3a1d6d340bb732d81a",
          sha256 = "sha256-zHHy75iwWFN5dm+qjtmt2p1VqPIPirmTDOh3feSnEvg=",
        },
        build = {
          system = "cargo",
          flags = ["--release", "--locked", "-p", "kiln-cli", "--bin", "kiln2"],
          env = {
            CARGO_PROFILE_RELEASE_LTO = "thin",
            CARGO_INCREMENTAL = "0",
          },
          output_bins = ["kiln2"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["rustc", "cargo", "lld", "pkg-config"],
          runtime_deps = ["glibc", "ca-certificates"],
        },
        smoke_test = {
          argv = ["kiln2", "--version"],
          expect_exit = 0,
        },
      },

      onixos-rescue = {
        name = "onixos-rescue",
        version = "0.1.0-f91210b3",
        category = "rescue",
        source = {
          url = "https://github.com/onixcomputer/OnixOS/archive/f91210b37774403a8e76e1d716bc022f3e78f2df.tar.gz",
          rev = "f91210b37774403a8e76e1d716bc022f3e78f2df",
          blake3 = "70894cc0bc80ada8f289366e75745e330bf0459280e28a5119967b217f16b66f",
          sha256 = "sha256-INEhJY6JShtvNwtobuqWpKRrQ29wO/sDLyF5H3Kw4/0=",
        },
        build = {
          system = "cargo",
          flags = ["--release", "--locked", "-p", "onixos-rescue", "--bin", "onixos-rescue"],
          env = {
            CARGO_PROFILE_RELEASE_LTO = "thin",
            CARGO_INCREMENTAL = "0",
          },
          output_bins = ["onixos-rescue"],
        },
        abi = {
          isolated = true,
          rpath_mode = "origin",
          early_cutoff_hash_scope = "public_abi",
          build_deps = ["rustc", "cargo", "lld"],
          runtime_deps = ["musl"],
        },
        smoke_test = {
          argv = ["onixos-rescue", "--version"],
          expect_exit = 0,
        },
      },
    },
  } | Tier1RecipeCatalog
in
catalog_data
& {
  _validate_catalog | not_exported = _validate_catalog_impl,
  Tier1RecipeCatalog | not_exported = Tier1RecipeCatalog,
  _required_tier1_packages | not_exported = required_tier1_packages,
  _required_onix_core_packages | not_exported = required_onix_core_packages,
}
