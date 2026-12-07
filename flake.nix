{
  description = "Onix Infrastructure";

  nixConfig = {
    extra-substituters = [
      "https://devenv.cachix.org"
      "https://nix-community.cachix.org"
    ];
    extra-trusted-public-keys = [
      "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
    ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

    bootvine = {
      url = "git+https://codeberg.org/wvhulle/bootvine?rev=a7e33b453a82ecfe9e98d060008b3b20b6924f62";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rust-overlay.follows = "rust-overlay";
    };

    earwig = {
      url = "github:adeci/earwig";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.treefmt-nix.follows = "treefmt-nix";
    };

    # Shared Onix package overlay. Package definitions live there, not in pkgs/.
    onixpkgs = {
      url = "git+ssh://git@github.com/OnixResearch/onixpkgs.git";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        llm-agents.follows = "llm-agents";
        wrappers.follows = "wrappers";
        treefmt-nix.follows = "treefmt-nix";
      };
    };

    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/stable/1.0.1.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Native Linux Rune client for existing Rex servers. Keep its own nixpkgs
    # and zig pins so upstream Cachix hits and Rust/Zig toolchain versions match.
    rex-rune = {
      url = "github:shuv1337/rex-rune/v0.16.5";
    };

    devenv = {
      url = "github:cachix/devenv";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Experimental DGX machine lifecycle from cachix/devenv#3073.
    # Keep this exact canary separate from the default development shell.
    devenv-machines = {
      url = "github:cachix/devenv/6e61f6a12f730b81228f70ee2487320fdbb1e2fc";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix = {
      url = "github:onixcomputer/nix";
      # The fork still carries packaging/patches/0001-Fix-uncaught_exceptions-...
      # (boostorg/context 58832123) and injects it as the first boost patch,
      # so any nixpkgs that also applies the 0921b9f (BOOST_NOINLINE) and
      # 58832123 pair for boost 1.88-1.92 breaks the patch sequence and boost
      # cannot build. release-26.05 gained that pair in b5e044308f12
      # (2026-08-02) and builds boost 1.89.0, so the channel tip is not safe.
      # Pin the immutable build-4193 snapshot the fork was already locked to
      # instead of the moving channels.nixos.org tarball, so `nix flake
      # update` cannot silently advance into the broken zone. When the fork
      # drops its local patch, resolve the current channel tip with the
      # multiverse and pin that commit here:
      #   nix eval --raw github:fzakaria/nixpkgs-multiverse#multiverse.x86_64-linux.releaseTips."26.05".rev
      # (see AGENTS.md "Flake evaluation").
      inputs.nixpkgs.url = "https://releases.nixos.org/nixos/26.05/nixos-26.05.4193.a50de1b7d8a5/nixexprs.tar.xz";
      inputs.flake-parts.follows = "flake-parts";
    };

    nix-grpc-store = {
      url = "github:Mic92/nix-grpc-store/d3b71ce0c7fa61b7b70e8b1e0b5b1245c54c242c";
      flake = false;
    };

    onix-wasm = {
      url = "github:onixcomputer/onix-wasm";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # OnixOS consumer library. flake-outputs/onixos.nix builds the machines in
    # onixos/inventory.ncl with its mkFlake (Nix backend) next to Clan's
    # nixosConfigurations. Its own nixpkgs and onix-wasm pins stay unfollowed:
    # the Nickel WASM plugin is only known to work with OnixOS's toolchain.
    onix-modules.url = "git+ssh://git@github.com/onixcomputer/OnixOS.git?ref=refs/heads/onixos-systemd-host";

    # OnixOS maps public artifact files to nixos-artifacts' `artifacts.store`
    # options; mkFlake requires the module once any public file is declared.
    nixos-artifacts = {
      url = "github:mrVanDalo/nixos-artifacts";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    srvos = {
      url = "github:nix-community/srvos";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-facter-modules.url = "github:nix-community/nixos-facter-modules";

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Unaudited vault prototype: opt-in only, never a default keyring.
    factorseal = {
      url = "github:cachix/factorseal/848c0ceb9f500b7be5d6a15e63d8113ddcde619a";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    fast-nix-gc = {
      url = "github:Mic92/fast-nix-gc";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.treefmt-nix.follows = "treefmt-nix";
    };

    systems.url = "github:nix-systems/default";

    adios-flake.url = "github:Mic92/adios-flake";

    # Kept as a top-level input so upstream dependencies that use
    # flake-parts all share a single copy via follows.
    flake-parts.url = "github:hercules-ci/flake-parts";
    flake-parts.inputs.nixpkgs-lib.follows = "nixpkgs";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    clan-core = {
      url = "git+https://git.clan.lol/clan/clan-core?ref=main&shallow=1";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
        treefmt-nix.follows = "treefmt-nix";
        disko.follows = "disko";
        sops-nix.follows = "sops-nix";
        systems.follows = "systems";
      };
    };
    wrappers = {
      url = "github:brittonr/wrappers";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    grub2-themes = {
      url = "github:vinceliuice/grub2-themes";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    buildbot-nix = {
      url = "github:nix-community/buildbot-nix";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        treefmt-nix.follows = "treefmt-nix";
      };
    };
    niks3 = {
      url = "github:Mic92/niks3/e64338d774d97249ce0ace37a59767e72b5b52fb"; # v1.13.0
      inputs = {
        nixpkgs.follows = "nixpkgs";
        treefmt-nix.follows = "treefmt-nix";
      };
    };
    hercules-ci-effects = {
      url = "github:hercules-ci/hercules-ci-effects";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
      };
    };
    upmpdcli = {
      url = "github:brittonr/upmpdcli";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    pinenote-nixos = {
      url = "github:WeraPea/pinenote-nixos";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    multiverse.url = "github:fzakaria/nixpkgs-multiverse";
    # Packages only; inventory/tags/omnibin.nix explains why its module is not used.
    omnibin = {
      url = "github:fzakaria/omnibin";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixdelta = {
      url = "github:adeci/nixdelta";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-hardware.url = "github:NixOS/nixos-hardware/master";
    # Keep the Asahi kernel and module on the cohort that booted the Mac Pro.
    nixos-apple-silicon.url = "github:nix-community/nixos-apple-silicon/d01179ea63a945e81e344e3468c4d5964e89d329";
    dgx-spark = {
      url = "github:graham33/nixos-dgx-spark";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
        disko.follows = "disko";
        pre-commit-hooks.follows = "pre-commit-hooks-nix";
      };
    };
    # Retain the validated package cohort for the already-running native Sparks.
    spark-nixos.url = "github:OnixResearch/spark-nixos/1abf9f9efa56ba097d3728a2ecb2362d4746675f";
    niri = {
      url = "github:niri-wm/niri";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    wl-walls = {
      url = "github:brittonr/wl-walls";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    noctalia = {
      url = "github:noctalia-dev/noctalia-shell";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    noctalia-plugins = {
      url = "github:Mic92/noctalia-plugins";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nitrous = {
      url = "github:pinpox/nitrous";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    mercury-cli = {
      url = "github:MercuryTechnologies/mercury-cli";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    kli.url = "github:kleisli-io/kli";
    llm-agents = {
      url = "github:numtide/llm-agents.nix";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
        treefmt-nix.follows = "treefmt-nix";
        systems.follows = "systems";
      };
    };
    # onixpkgs' static-plugin-registry.patch applies to herdr 0.9.3 but not to
    # the 0.9.4+ in llm-agents. Take herdr from the last llm-agents revision
    # with 0.9.3 until onixpkgs ports the patch, then drop this input.
    llm-agents-herdr = {
      url = "github:numtide/llm-agents.nix/3a0663dd7292a437e5ff58cc69a7692e0655744f";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
        treefmt-nix.follows = "treefmt-nix";
        systems.follows = "systems";
      };
    };
    # brittonr/underclass `main` is upstream `main` plus the OpenCode Go backend (ADR 0027).
    # r[impl onix.underclass.opencode_go.backend]
    underclass = {
      url = "github:brittonr/underclass";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        systems.follows = "systems";
        devenv.follows = "devenv";
      };
    };
    tenstorrent-nix = {
      url = "git+ssh://git@github.com/OnixResearch/tenstorrent.nix.git";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
        treefmt-nix.follows = "treefmt-nix";
        systems.follows = "systems";
      };
    };
    # The served Qwen build is fixed by its admission receipts in
    # tenstorrent.nix: both bind
    # /nix/store/aj5wfbg0slndcp7szj9h9jggqczli77c-qwen38-0.1.0 and the execution
    # identity /nix/store/wlbzj42qsynbn2isa5xgf988yrad1nxd-qwen36-execution-identity-0.1.0.
    # That package was built from tenstorrent.nix with the nixpkgs revision its
    # own flake.lock pins (8bb9ed7f, python 3.13.13 / nickel 1.16.0 / bash
    # 5.3p9). Evaluating the same tree against this flake's nixpkgs (5adc508,
    # python 3.14.8) produces a different derivation and would not be admitted.
    # Pin that one revision for the served package only; every other host
    # package keeps following `nixpkgs`.
    nixpkgs-qwen38-admitted.url = "github:NixOS/nixpkgs/8bb9ed7f1fa4f7a0954eff2e73da41c6d8d39682";
    tt-kmd = {
      url = "github:tenstorrent/tt-kmd/ttkmd-2.10.0";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
        systems.follows = "systems";
      };
    };

    # Dev tooling inputs (previously in dev/flake.nix partition)
    brittonpi = {
      url = "git+ssh://git@github.com/brittonr/pi.git";
      flake = false;
    };
    cairn = {
      url = "git+ssh://git@github.com/OnixResearch/cairn.git";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixfmt-rs = {
      url = "github:Mic92/nixfmt-rs";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.treefmt-nix.follows = "treefmt-nix";
    };
    pre-commit-hooks-nix = {
      url = "github:cachix/pre-commit-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    mics-skills = {
      url = "github:Mic92/mics-skills";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        treefmt-nix.follows = "treefmt-nix";
      };
    };

    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    drift = {
      url = "github:brittonr/drift/bb8c23f97c37bb48775d96699a2a1b8dbe26f8be";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        rust-overlay.follows = "rust-overlay";
      };
    };
    ki-editor = {
      url = "github:ki-editor/ki-editor";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        rust-overlay.follows = "rust-overlay";
      };
    };
    # cargo-octet bundles nixpkgs' cargo-llvm-cov, whose test suite fails on
    # current nixpkgs (Hydra fails it too). Build Octet against the last
    # nixpkgs where it passes; follow `nixpkgs` again once that is fixed.
    nixpkgs-octet.url = "github:NixOS/nixpkgs/b6c8664de9b6cc07fe5666a29f91884ba81197c4";
    tigerstyle = {
      url = "github:onixresearch/octet";
      inputs = {
        nixpkgs.follows = "nixpkgs-octet";
        rust-overlay.follows = "rust-overlay";
      };
    };

    kiln = {
      url = "git+https://seed.radicle.garden/z2wsvXm5S2sJGvuV1k5JHiwi1PbKE.git?rev=8c9338e5c10a0e16ee3042d11583ccccf6efe7e9";
      inputs.octet.follows = "tigerstyle";
    };
    kiln-canary = {
      url = "git+https://seed.radicle.garden/z2wsvXm5S2sJGvuV1k5JHiwi1PbKE.git?rev=69c0a6ac454d7291e4aed12fd72a6f2c31636e76";
      inputs.octet.follows = "tigerstyle";
    };
    kiln-ci-legacy = {
      url = "git+https://seed.radicle.garden/z2wsvXm5S2sJGvuV1k5JHiwi1PbKE.git?rev=8821e9adf15ad28838025bfbdd2e09c8d76fe5db";
    };
    lattice = {
      url = "git+ssh://git@github.com/OnixResearch/lattice.git?rev=feb16b911a23e36d22d1359e44a9bc6b692cc98c";
      inputs.octet.follows = "tigerstyle";
    };
    lattice-canary = {
      url = "git+ssh://git@github.com/OnixResearch/lattice.git?rev=c513d94d89e901ffa56ae67f375f973e55958e42";
      inputs.octet.follows = "tigerstyle";
    };
    # Opt-in Kiln implementation cohort (modules/kiln-implementer, Kiln #49).
    # Separate from the canary/CI pins above, which stay unchanged. Each
    # producer keeps its own lock so the built executables are the ones its
    # repository qualifies; only Cairn is shared, at the revision Lattice
    # locks (its gate contract is byte-identical to Kiln's vendored
    # verifier import at 15f00875). The receipt is
    # modules/kiln-implementer/compatibility-receipt.json.
    kiln-implementation.url = "git+https://github.com/OnixResearch/kiln.git?rev=09326e92251c5a3dc690b5e707a586837c3e5202";
    lattice-implementation = {
      url = "git+https://github.com/OnixResearch/lattice.git?rev=7fb6dc473c2cd7ae23282f515c741d398e885fcf";
      inputs.cairn.follows = "cairn-implementation";
    };
    cairn-implementation = {
      url = "git+https://github.com/OnixResearch/cairn.git?rev=47ea1b867c44b026c030b535f9a1041950c482a0";
      inputs.artifact.url = "git+https://github.com/OnixResearch/onix-artifact.git?rev=e41340bec587b6d049b5cc518ec7db925dde84be";
    };
    # The OMP reference Lattice's JSONL adapter and Kiln's worker contract pin.
    omp-implementation.url = "github:can1357/oh-my-pi/e325ffc73ab86e03bdd20a91b77d8e2b3964c906";
    # Kiln's fleet orchestration (docs/kiln-fleet.md): `kiln-fleet` on the
    # coordinator, the agent hosts and every swarm member.
    kiln-fleet = {
      url = "git+https://github.com/OnixResearch/kiln.git?rev=162f09f7ab69464677c30c579526b730292d6fd7";
    };
    # Mantle deterministic build system (Nickel-authored derivations on Nix store protocol).
    mantle = {
      url = "git+https://github.com/OnixResearch/mantle.git?rev=711b47b9298c255a2c42c4ebc2705c5adbec650a";
    };
    # Minimal 60 FPS native iced desktop Steering Cockpit for Kiln Factory.
    kiln-cockpit-gui = {
      url = "git+https://github.com/OnixResearch/kiln-cockpit-gui.git?rev=d2f38cde1668c8bf51512321945f5dd1244c0e50";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    musnix = {
      url = "github:musnix/musnix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Renews NNTP server over iroh (aspen1 slime + private swarm news).
    # 40354b5db42c fixes render.rs month sort, skips idle snapshot/HTML rewrites,
    # adds Open Claims dashboard + capped Authors index + a/index.html, adds MCP
    # post session / read last / --no-shared-cursor, and adds groupDescriptions.
    renews = {
      url = "github:brittonr/renews/40354b5db42cf7a7b85bd340e5367d73118bf196";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Saved-machine gateway; keep the requested main revision reproducible.
    herdr-iroh = {
      url = "github:brittonr/herdr-iroh/a342b855dbd6483fe6407baba69d28ecdac71501";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Aspen's live Raft cohort (inventory/tags/molten-raft-cohort.nix,
    # docs/molten-raft-cohort.md). Pinned to the exact Aspen commit whose
    # startup source binding the cohort evidence measures. No follows: a
    # nixpkgs override would rebuild the binding into another store path.
    molten.url = "git+ssh://git@github.com/brittonr/aspen.git?rev=c0478e0ad989ce31ac0df0c906831d408da9b0e4";
    # The register-model checker the cohort workload names (`model_ref`):
    # OnixOS semantic-history-contract at the revision Aspen's
    # scripts/live-reliability-campaign.sh pins. Private, so it stays a
    # separate input; its own lock decides its transitive pins.
    molten-checker.url = "git+ssh://git@github.com/onixcomputer/OnixOS.git?rev=05fe8ac801bfdb9c852f075376fec9afe9877fa2";
  };

  outputs =
    inputs@{ adios-flake, ... }:
    adios-flake.lib.mkFlake {
      inherit inputs;
      inherit (inputs) self;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
        "x86_64-darwin"
      ];
      modules = [
        ./flake-outputs/checks.nix # machine builds, vars, packages, devShells
        ./flake-outputs/dev-env.nix # formatter, pre-commit, devShells, MCP
        ./flake-outputs/tools.nix # CLI tools (acl, vars, tags, merge-when-green, etc.)
        ./flake-outputs/ttwkv7.nix # Unfree standalone TT-Metalium operator package
        ./flake-outputs/factorseal.nix # Opt-in hardware vault prototype
        ./flake-outputs/kiln-implementation.nix # Opt-in exact-cohort implementer qualification
      ];
      flake =
        # onixos.nix comes last: its nixosConfigurations is Clan's with the
        # cut-over machines replaced by their OnixOS builds.
        (import ./flake-outputs/clan.nix {
          inherit (inputs) self;
          inherit inputs;
        })
        // (import ./flake-outputs/effects.nix { inherit inputs; })
        // (import ./flake-outputs/onixos.nix {
          inherit (inputs) self;
          inherit inputs;
        });
    };
}
