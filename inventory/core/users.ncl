# User inventory — source of truth.
#
# Defines user instances (password/groups) and home-manager profile
# assignments. Validated by Nickel contracts at export time.
#
# `profilesBasePath` is intentionally omitted — it's a Nix path that
# gets injected by inventory/core/default.nix after evaluation.
#
# Workflow:
#   1. Edit this file
#   2. Run: ncl export inventory/core/users.ncl
#   3. Contracts check profile names, tags, machine refs — typos fail immediately
#   4. Commit .ncl
#
let { ValidateUserRefs, .. } = import "user-contracts.ncl" in

{
  instances = {

    # Password generation via upstream clan-core users module.
    # Groups are set here; UID, shell, and SSH keys are in tags/all.nix.
    user-brittonr = {
      module = { name = "users", input = "clan-core" },
      roles.default = {
        tags.nixos = {},
        # Existing native accounts are owned by the kindling-spark tag.
        machines = {
          spark-e442.settings.systemUser = false,
          spark-6d1b.settings.systemUser = false,
          spark-a0a0.settings.systemUser = false,
        },
        settings = {
          user = "brittonr",
          prompt = true,
          groups = [
            "wheel",
            "networkmanager",
            "video",
            "audio",
            "input",
            "kvm",
            "docker",
            "dialout",
            "disk",
          ],
        },
      },
    },

    # Home-manager profiles per machine group.
    # Server/headless machines: base + dev
    hm-server = {
      module = { name = "home-manager-profiles", input = "self" },
      roles.default = {
        tags.hm-server = {},
        settings = {
          username = "brittonr",
          profiles = ["base", "dev"],
        },
      },
    },

    # Laptop machines: base + dev + noctalia + social
    hm-laptop = {
      module = { name = "home-manager-profiles", input = "self" },
      roles.default = {
        tags.hm-laptop = {},
        settings = {
          username = "brittonr",
          profiles = ["base", "dev", "noctalia", "social"],
        },
      },
    },

    # Aspen3 also needs the creative tools profile, which includes OrcaSlicer.
    hm-aspen3-creative = {
      module = { name = "home-manager-profiles", input = "self" },
      roles.default = {
        machines.aspen3 = {},
        settings = {
          username = "brittonr",
          profiles = ["creative"],
        },
      },
    },

    # Herdr config and Neovim integration for machines with the wrapped package.
    # r[impl onix.herdr.fleet.profile]
    hm-herdr-fleet = {
      module = { name = "home-manager-profiles", input = "self" },
      roles.default = {
        machines = {
          aspen1 = {},
          aspen2 = {},
          aspen3 = {},
          bonsai = {},
        },
        settings = {
          username = "brittonr",
          profiles = ["herdr"],
        },
      },
    },

    # The Darwin laptop joins the same Herdr setup. Its Home Manager state
    # version is in the Home Manager format, not nix-darwin's system version.
    hm-britton-air-herdr = {
      module = { name = "home-manager-profiles", input = "self" },
      roles.default = {
        machines.britton-air = {},
        settings = {
          username = "brittonr",
          profiles = ["herdr"],
          homeStateVersion = "26.05",
        },
      },
    },

    # Apply the managed Cargo Kache wrapper to every RustFS node. The matching
    # machine-level service owns each daemon, configuration, and credential.
    hm-kache-fleet = {
      module = { name = "home-manager-profiles", input = "self" },
      roles.default = {
        machines = {
          aspen1 = {},
          aspen3 = {},
          britton-desktop = {},
        },
        settings = {
          username = "brittonr",
          profiles = ["kache"],
        },
      },
    },

    # Desktop: interactive profiles plus personal Radicle supervision.
    hm-desktop = {
      module = { name = "home-manager-profiles", input = "self" },
      roles.default = {
        machines.britton-desktop = {},
        settings = {
          username = "brittonr",
          profiles = ["base", "dev", "noctalia", "creative", "social", "media", "herdr", "radicle", "meshtop"],
          homeStateVersion = "26.05",
        },
      },
    },
  },
}
  | ValidateUserRefs
