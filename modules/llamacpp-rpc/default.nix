# Distributed LLM inference via llama.cpp RPC.
#
# Two roles:
#   worker — runs ggml-rpc-server exposing GPU to the cluster over fast-link
#   server — runs llama-server distributing layers across local + remote GPUs
{ schema }:
{ lib, ... }:
let
  mkSettings = import ../../lib/mk-settings.nix { inherit lib; };
in
{
  _class = "clan.service";

  manifest = {
    name = "llamacpp-rpc";
    readme = "Distributed LLM inference via llama.cpp RPC over high-speed interconnect";
    description = "Distributed LLM inference via llama.cpp RPC over high-speed interconnect";
    categories = [
      "AI/ML"
      "Inference"
    ];
  };

  roles = {
    # ── Worker role ──────────────────────────────────────────────
    worker = {
      description = "RPC worker node exposing GPU to the inference cluster";
      interface = mkSettings.mkInterface schema.worker;

      perInstance =
        { extendSettings, ... }:
        {
          nixosModule =
            {
              config,
              pkgs,
              lib,
              ...
            }:
            let
              ms = import ../../lib/mk-settings.nix { inherit lib; };
              settings = extendSettings (ms.mkDefaults schema.worker);
            in
            import ./mk-nixos-config.nix {
              inherit
                config
                lib
                pkgs
                settings
                ;
              role = "worker";
            };
        };
    };

    # ── Server role ──────────────────────────────────────────────
    server = {
      description = "Main inference node running llama-server with RPC backends";
      interface =
        { lib, ... }:
        let
          ms = import ../../lib/mk-settings.nix { inherit lib; };
          base = ms.mkInterface schema.server;
        in
        base
        // {
          options = base.options // {
            # model uses NixOS submodule — override the schema-generated record type
            model = lib.mkOption {
              type = lib.types.nullOr (
                lib.types.submodule {
                  options = {
                    repo = lib.mkOption {
                      type = lib.types.str;
                      description = "HuggingFace repository";
                    };
                    file = lib.mkOption {
                      type = lib.types.str;
                      description = "GGUF filename within the repository";
                    };
                  };
                }
              );
              default = null;
              description = "HuggingFace model to download. Null disables auto-download.";
            };
          };
        };

      perInstance =
        { extendSettings, ... }:
        {
          nixosModule =
            {
              config,
              pkgs,
              lib,
              ...
            }:
            let
              ms = import ../../lib/mk-settings.nix { inherit lib; };
              settings = extendSettings (ms.mkDefaults schema.server);
            in
            import ./mk-nixos-config.nix {
              inherit
                config
                lib
                pkgs
                settings
                ;
              role = "server";
            };
        };
    };
  };
}
