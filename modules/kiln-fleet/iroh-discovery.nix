# Declarative Iroh discovery topology for fixed LAN hosts vs roaming laptops
# (`kiln.iroh-discovery.v1` at `/etc/kiln/iroh-discovery.json`).
#
# - Fixed LAN hosts (`britton-desktop`, `aspen1`, `aspen3`, `aspen2`) operate
#   in `lan_direct_only` mode: static RFC1918 IPv4 + Ed25519 EndpointIds,
#   `mdns_enabled = false`, `public_dht_enabled = false`, `relay_urls = []`.
# - Roaming laptops (`britton-fw`, `bonsai`, `britton-mac-pro`) operate in
#   `roaming_mdns_plus_self_relay` mode: local mDNS + our self-hosted relay
#   (`https://relay.onix.computer`), zero Tailscale, zero third-party
#   `n0.computer` relays, zero public Mainline BitTorrent DHT.
{
  config,
  inputs ? {
    self = ../..;
  },
  lib,
  pkgs,
  ...
}:
let
  fleet = import ./lib.nix {
    inherit lib;
    self = inputs.self or ../..;
  };
  discovery = fleet.roamingDiscovery;
  cfg = config.onix.kilnFleet.irohDiscovery;
  json = pkgs.formats.json { };

  hostName = config.networking.hostName or "";
  isFixedLanVoter = discovery.isFixedLanVoter hostName;
  isThirdPartyRelay = url: lib.hasInfix "n0.computer" url || lib.hasInfix "iroh.network" url;

  discoveryDoc = discovery.configFor {
    host = hostName;
    inherit (cfg)
      mode
      selfHostedRelayUrl
      mdnsEnabled
      publicDhtEnabled
      extraRelayUrls
      ;
  };

  discoveryFile = json.generate "kiln-iroh-discovery-${if hostName != "" then hostName else "host"}.json" discoveryDoc;
in
{
  options.onix.kilnFleet.irohDiscovery = {
    enable = lib.mkEnableOption ''
      declarative `/etc/kiln/iroh-discovery.json` (`kiln.iroh-discovery.v1`)
      Iroh discovery topology separating fixed LAN direct peers from roaming
      laptops using mDNS and our self-hosted `iroh-relay`
    '';

    mode = lib.mkOption {
      type = lib.types.enum [
        "lan_direct_only"
        "roaming_mdns_plus_self_relay"
      ];
      default = discovery.defaultModeFor hostName;
      description = ''
        Discovery mode for this host:
        - `"lan_direct_only"`: fixed LAN hosts (`britton-desktop`, `aspen1`,
          `aspen3`, `aspen2`) with static RFC1918 IPv4 peers and zero WAN relay
          or mDNS dependency.
        - `"roaming_mdns_plus_self_relay"`: roaming laptops (`britton-fw`,
          `bonsai`, `britton-mac-pro`) with local mDNS and self-hosted relay
          URLs only.
      '';
    };

    selfHostedRelayUrl = lib.mkOption {
      type = lib.types.str;
      default = discovery.defaultRelayUrl;
      description = ''
        Primary self-hosted `iroh-relay` URL used by roaming hosts (default
        `https://relay.onix.computer`). Third-party `n0.computer` /
        `iroh.network` relays are rejected by assertion.
      '';
    };

    extraRelayUrls = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Optional additional self-hosted relay URLs for roaming hosts. Must
        remain empty in `lan_direct_only` mode and may never reference
        third-party `n0.computer` relays.
      '';
    };

    mdnsEnabled = lib.mkOption {
      type = lib.types.bool;
      default = cfg.mode == "roaming_mdns_plus_self_relay";
      description = ''
        Whether local mDNS discovery is enabled (`true` for roaming laptops,
        `false` for fixed LAN hosts with static RFC1918 addresses).
      '';
    };

    publicDhtEnabled = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether public Mainline BitTorrent DHT discovery is enabled. Always
        `false` to prevent fleet metadata leakage; enabling on fixed LAN voters
        or fleet hosts is rejected by assertion.
      '';
    };

    configFile = lib.mkOption {
      type = lib.types.path;
      readOnly = true;
      default = discoveryFile;
      description = "Generated `/etc/kiln/iroh-discovery.json` store path (read-only).";
    };
  };

  config = {
    assertions = [
      {
        assertion = !cfg.enable || !isFixedLanVoter || !cfg.publicDhtEnabled;
        message = "modules/kiln-fleet/iroh-discovery.nix: fixed LAN Raft voter '${hostName}' must NEVER enable public Mainline DHT (publicDhtEnabled = true is forbidden)";
      }
      {
        assertion =
          !cfg.enable
          || !isFixedLanVoter
          || (cfg.mode == "lan_direct_only" && discoveryDoc.relay_urls == [ ]);
        message = "modules/kiln-fleet/iroh-discovery.nix: fixed LAN Raft voter '${hostName}' must stay in 'lan_direct_only' mode with zero WAN relay URLs (got mode='${cfg.mode}', relay_urls=${builtins.toJSON discoveryDoc.relay_urls})";
      }
      {
        assertion = !cfg.enable || !cfg.publicDhtEnabled;
        message = "modules/kiln-fleet/iroh-discovery.nix: public Mainline BitTorrent DHT must remain disabled fleet-wide to avoid metadata leakage";
      }
      {
        assertion = !cfg.enable || cfg.mode != "lan_direct_only" || discoveryDoc.relay_urls == [ ];
        message = "modules/kiln-fleet/iroh-discovery.nix: mode 'lan_direct_only' forbids WAN relay_urls (got ${builtins.toJSON discoveryDoc.relay_urls})";
      }
      {
        assertion = !cfg.enable || lib.all (url: !(isThirdPartyRelay url)) discoveryDoc.relay_urls;
        message = "modules/kiln-fleet/iroh-discovery.nix: third-party n0.computer / iroh.network relays are forbidden; use self-hosted relays only";
      }
      {
        assertion =
          !cfg.enable
          || cfg.mode != "roaming_mdns_plus_self_relay"
          || (
            discoveryDoc.relay_urls != [ ]
            && lib.all (
              url: lib.hasPrefix "https://" url || lib.hasPrefix "http://" url
            ) discoveryDoc.relay_urls
          );
        message = "modules/kiln-fleet/iroh-discovery.nix: roaming mode requires at least one valid http(s):// self-hosted relay URL";
      }
      {
        assertion =
          !cfg.enable
          || (
            builtins.length discoveryDoc.fixed_lan_peers == 4
            && lib.all (
              peer:
              (lib.hasPrefix "192.168." peer.lan_address || lib.hasPrefix "10." peer.lan_address)
              && builtins.match "^[0-9a-f]{64}$" peer.endpoint_id != null
            ) discoveryDoc.fixed_lan_peers
          );
        message = "modules/kiln-fleet/iroh-discovery.nix: fixed_lan_peers must contain the 4 canonical RFC1918 LAN peers with 64-hex Ed25519 EndpointIds";
      }
    ];

    environment.etc."kiln/iroh-discovery.json" = lib.mkIf cfg.enable {
      source = discoveryFile;
    };

    environment.variables = lib.mkIf cfg.enable {
      KILN_IROH_DISCOVERY_FILE = "/etc/kiln/iroh-discovery.json";
    };
  };
}
