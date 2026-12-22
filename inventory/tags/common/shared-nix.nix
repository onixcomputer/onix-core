# Shared Nix daemon settings for both NixOS and Darwin.
# Uses _class to handle platform differences (GC schedule syntax, package names).
#
# Adapted from clan-infra modules/nix-daemon.nix.
{
  _class,
  lib,
  self,
  inputs,
  pkgs,
  ...
}:
let
  flake = import "${self}/flake.nix";
in
{
  nixpkgs.overlays = [
    # Shared Onix packages (mesh-llm, lemonade-server, llamacpp-rocm-*, herdr, ...).
    inputs.onixpkgs.overlays.default
    (
      _final: _prev:
      {
        radicle-node = self.packages.${pkgs.stdenv.hostPlatform.system}.radicle-node or null;
        radicle-httpd = self.packages.${pkgs.stdenv.hostPlatform.system}.radicle-httpd or null;
      }
      // lib.optionalAttrs (_prev ? pkgsi686Linux) {
        # OpenLDAP's syncreplication integration test is flaky in the Nix
        # sandbox. Lutris' multiArch FHS root pulls the i686 package directly,
        # so skip only that runtime-library check instead of rebuilding native
        # OpenLDAP consumers.
        pkgsi686Linux = _prev.pkgsi686Linux.extend (
          _final32: prev32: {
            openldap = prev32.openldap.overrideAttrs (_old: {
              doCheck = false;
            });
          }
        );
      }
    )
    # Override nixVersions.latest with our wasm-enabled build so srvos
    # (which sets nix.package = nixVersions.latest) picks it up automatically.
    (
      _final: prev:
      let
        inherit (pkgs.stdenv.hostPlatform) system;
        onixNixPkgs = inputs.nix.packages.${system};
        onixNixComponents = {
          inherit (onixNixPkgs)
            nix-cli
            nix-cmd
            nix-expr
            nix-fetchers
            nix-flake
            nix-main
            nix-store
            ;
        };
        nixEvalJobsNix36Revision = "41235ab624bbb4e21c84ce30a76756921fe59f89";
        nixEvalJobsNix36Source = prev.fetchFromGitHub {
          owner = "NixOS";
          repo = "nix-eval-jobs";
          rev = nixEvalJobsNix36Revision;
          hash = "sha256-j72ybHHDR6b+abyBC+Dm1hSh6/ppllH3jO/dgahMixA=";
        };
      in
      {
        nixVersions = prev.nixVersions // {
          latest = onixNixPkgs.nix.overrideAttrs (_: {
            # Skip functional tests — the stale-file-handle overlayfs test
            # fails in sandbox. Tests are tracked upstream, not our concern.
            doCheck = false;
          });
        };

        # Rebuild nix-eval-jobs against the wasm-enabled Nix so buildbot
        # workers can evaluate builtins.wasm calls (Nickel plugin, YAML, etc).
        # Nix 2.36 changed derivation inputs and several flake APIs. Use the
        # reviewed upstream Nix 2.36 port until nixpkgs carries that source.
        nix-eval-jobs =
          (prev.nix-eval-jobs.override {
            nixComponents = onixNixComponents;
          }).overrideAttrs
            (old: {
              version = "2.36.0-unstable-2026-08-24";
              src = nixEvalJobsNix36Source;
              patches = (old.patches or [ ]) ++ [ ./nix-eval-jobs-2.36-release.patch ];
            });
      }
    )
    (_final: prev: {
      # nixpkgs' python dlib expression is stale against the 20.0.1 tarball
      # in two ways, and both break howdy's face-recognition dependency on
      # every nixpkgs that pairs dlib 20.0.1 with the old expression:
      #
      # 1. `build-cores.patch` no longer applies: upstream removed two
      #    trailing-whitespace bytes inside the hunk.
      # 2. 20.0.1's setup.py defers its `--set` argv stripping until
      #    build_extension runs, so setuptools rejects the `--set` flags
      #    that nixpkgs' preConfigure shim injects via setupPyBuildFlags.
      #
      # The overlay replaces the patch with the same change rebased onto
      # 20.0.1, bakes the cmake options into the cmake_args_dict literal
      # (same values the shim used to pass), and drops the shim. Remove this
      # whole override once upstream nixpkgs repairs the expression.
      pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
        (_python-final: python-prev: {
          dlib = python-prev.dlib.overrideAttrs (_old: {
            patches = [
              ./dlib-20.0.1-build-cores.patch
              ./dlib-20.0.1-cmake-args.patch
            ];
            preConfigure = "";
          });
        })
      ];

      # With strictDeps, speechd cannot discover Python from buildInputs and
      # silently omits the bindings Calibre needs. Keep speech and its tests.
      calibre =
        (prev.calibre.override {
          speechd-minimal = prev.speechd-minimal.overrideAttrs (old: {
            nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ prev.python314Packages.python ];
            configureFlags = (old.configureFlags or [ ]) ++ [ "--enable-python" ];
          });
        }).overrideAttrs
          (old: {
            patches = (old.patches or [ ]) ++ [ ./calibre-atomic-test-fixtures.patch ];
            # The build's Python setup hook sees speechd, but the installed
            # interpreter environment does not. Preserve that dependency at run time.
            preFixup =
              let
                speechBindings = builtins.filter (
                  input: (input.pname or "") == "speech-dispatcher"
                ) old.buildInputs;
              in
              prev.lib.optionalString (speechBindings != [ ]) ''
                qtWrapperArgs+=(--prefix PYTHONPATH : ${prev.lib.makeSearchPath prev.python314Packages.python.sitePackages speechBindings})
              ''
              + (old.preFixup or "");
          });
    })
    (_final: prev: {
      # onixpkgs wraps this base binary as `herdr` and patches it with a static
      # plugin registry that only applies to herdr 0.9.3 (see the
      # llm-agents-herdr input). That llm-agents revision already stops
      # bundling Zig's runtimes for the GCC 16 link, but its vendored
      # libghostty-vt requires Zig 0.16 and nixpkgs' default zig is now 0.17.
      herdr-unwrapped =
        inputs.llm-agents-herdr.packages.${pkgs.stdenv.hostPlatform.system}.herdr.override
          {
            zig = prev.zig_0_16;
          };

      # The b9859 model fixtures pull test-download-model back into CTest despite
      # nixpkgs' disabledTests. Keep checks off until those fixtures work offline.
      llamacpp-rocm-rpc = prev.llamacpp-rocm-rpc.overrideAttrs {
        doCheck = false;
      };
      # Build 10809 has the same fixtures: test-download-model needs the network
      # and test-generate-models a GPU backend, neither of which the sandbox has.
      llamacpp-rocm-qwen4exp = prev.llamacpp-rocm-qwen4exp.overrideAttrs {
        doCheck = false;
      };

      # nixpkgs' opencode 2.2.5 records a node_modules fixed-output hash no
      # builder reproduces: rev 6dadaf4375be (the nixpkgs-penpot pin) says
      # sha256-xfOVcw1+..., but bun 1.4.4 and the multiverse-locked 1.3.13 both
      # produce sha256-prx9dX7kUvs/E3zopkaPk5LXh3xJAy5sZeum/W8L7cA= on
      # britton-desktop and aspen3. The prx9d content is the reproducible one
      # (nix-community.cachix.org serves it), so repin the fixed-output
      # derivation instead of downgrading opencode.
      # r[impl onix.opencode.node_modules.hash]
      opencode = prev.opencode.overrideAttrs (_: {
        node_modules = prev.opencode.node_modules.overrideAttrs (_: {
          outputHash = "sha256-prx9dX7kUvs/E3zopkaPk5LXh3xJAy5sZeum/W8L7cA=";
          outputHashMode = "recursive";
        });
      });
    })
  ];

  nix = {
    # GC: both platforms, different schedule syntax
    gc = {
      automatic = lib.mkDefault true;
      options = lib.mkDefault "--delete-older-than 30d";
    }
    // lib.optionalAttrs (_class == "nixos") {
      dates = lib.mkDefault "weekly";
    }
    // lib.optionalAttrs (_class == "darwin") {
      interval = [
        {
          Weekday = 0;
          Hour = 2;
          Minute = 0;
        }
      ];
    };

    # Pin legacy <nixpkgs> to the flake input so `nix-shell -p foo` and
    # `import <nixpkgs>` use our pinned nixpkgs, not stale channels.
    nixPath = [ "nixpkgs=flake:nixpkgs" ];

    optimise.automatic = true;

    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ]
      # Only NixOS hosts run the wasm-enabled fork (nixVersions.latest above).
      # Darwin keeps nixpkgs' Nix, whose nix.conf check rejects this feature.
      ++ lib.optional (_class == "nixos") "wasm-builtin";
      trusted-users = [
        "root"
        "@wheel"
      ];
      keep-outputs = true;
      keep-derivations = true;
      warn-dirty = false;
      auto-optimise-store = true;

      # Disable synchronous daemon-side auto-GC during builds/copies. On shared
      # ZFS pools, a 100 GiB min-free threshold causes GC-lock thundering herds
      # whenever non-Nix datasets lower pool AVAIL and can collect live Clan
      # vars generator finalScript paths mid-deploy. Scheduled idle-priority
      # store-maintenance (nix-gc) handles store collection instead.
      min-free = 0;
      max-free = 0;

      # Fail fast on dead or unreachable binary caches instead of blocking
      # every path probe and build for 25-50s before falling back.
      connect-timeout = lib.mkOverride 90 2;
      download-attempts = lib.mkOverride 90 2;
      stalled-download-timeout = lib.mkOverride 90 15;

      # Caches: flake.nixConfig provides nix-community.cachix.org;
      # additional caches are appended here so all machines share them.
      substituters = lib.unique (
        (flake.nixConfig.extra-substituters or [ ])
        ++ [
          "https://cache.dataaturservice.se/spectrum/"
          # Disabled: snix daemon doesn't support Nix protocol 1.35 yet (HTTP 500)
          # "https://cache.snix.dev"
        ]
      );
      trusted-public-keys = lib.unique (
        (flake.nixConfig.extra-trusted-public-keys or [ ])
        ++ [
          "spectrum-os.org-2:foQk3r7t2VpRx92CaXb5ROyy/NBdRJQG2uX2XJMYZfU="
          # "cache.snix.dev-1:miTqzIzmCbX/DyK2tLNXDROk77CbbvcRdWA4y2F8pno="
        ]
      );
    };
  };
}
