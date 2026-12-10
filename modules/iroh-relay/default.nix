# Hardened self-hosted `iroh-relay` service for roaming Onix fleet clients
# (`britton-fw`, `bonsai`, `britton-mac-pro`) without Tailscale or third-party
# `n0.computer` relays.
#
# Config schema matches `pkgs.iroh-relay` 1.4.1 (`iroh-relay/src/main.rs`):
#   - `enable_relay` (bool, default true)
#   - `http_bind_addr` (SocketAddr, default "127.0.0.1:3340" for reverse-proxy /
#     Cloudflare Tunnel / Caddy TLS termination)
#   - `enable_quic_addr_discovery` (bool, default false; requires `[tls]`,
#     replaces legacy STUN in iroh-relay 1.x using UDP port 7842)
#   - `enable_metrics` (bool, default true)
#   - `metrics_bind_addr` (SocketAddr, default "127.0.0.1:9095")
#   - `key_cache_capacity` (optional usize)
#   - `access` ("everyone" or `{ allowlist = [ "<64-hex-endpoint-id>" ]; }`)
#   - `[tls]` (optional native TLS + QUIC Address Discovery config)
#   - `[limits]` (optional connection and per-client RX rate limits)
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.onix.irohRelay;
  toml = pkgs.formats.toml { };

  isWildcardBind =
    addr:
    addr == "0.0.0.0"
    || addr == "::"
    || addr == "[::]"
    || lib.hasPrefix "0.0.0.0:" addr
    || lib.hasPrefix "[::]:" addr
    || lib.hasPrefix ":::" addr;

  effectiveCertDir =
    if cfg.tls.certDir != null then
      cfg.tls.certDir
    else if cfg.tls.certMode == "LetsEncrypt" then
      "/var/lib/iroh-relay"
    else
      null;

  effectiveQuicBindAddr =
    if cfg.tls.quicBindAddr != null then
      cfg.tls.quicBindAddr
    else if cfg.enableQuicAddrDiscovery then
      "[::]:${toString cfg.quicPort}"
    else
      null;

  tlsAttr = {
    cert_mode = cfg.tls.certMode;
  }
  // lib.optionalAttrs (cfg.tls.httpsBindAddr != null) {
    https_bind_addr = cfg.tls.httpsBindAddr;
  }
  // lib.optionalAttrs (effectiveQuicBindAddr != null) {
    quic_bind_addr = effectiveQuicBindAddr;
  }
  // lib.optionalAttrs (cfg.tls.hostname != [ ]) {
    inherit (cfg.tls) hostname;
  }
  // lib.optionalAttrs (effectiveCertDir != null) {
    cert_dir = effectiveCertDir;
  }
  // lib.optionalAttrs (cfg.tls.manualCertPath != null) {
    manual_cert_path = cfg.tls.manualCertPath;
  }
  // lib.optionalAttrs (cfg.tls.manualKeyPath != null) {
    manual_key_path = cfg.tls.manualKeyPath;
  }
  // lib.optionalAttrs (cfg.tls.certMode == "LetsEncrypt") {
    prod_tls = cfg.tls.prodTls;
  }
  // lib.optionalAttrs (cfg.tls.contact != null) {
    inherit (cfg.tls) contact;
  };

  clientRxLimitsAttr =
    lib.optionalAttrs (cfg.limits.clientRxBytesPerSecond != null) {
      bytes_per_second = cfg.limits.clientRxBytesPerSecond;
    }
    // lib.optionalAttrs (cfg.limits.clientRxMaxBurstBytes != null) {
      max_burst_bytes = cfg.limits.clientRxMaxBurstBytes;
    };

  limitsAttr =
    lib.optionalAttrs (cfg.limits.acceptConnLimit != null) {
      accept_conn_limit = cfg.limits.acceptConnLimit;
    }
    // lib.optionalAttrs (cfg.limits.acceptConnBurst != null) {
      accept_conn_burst = cfg.limits.acceptConnBurst;
    }
    // lib.optionalAttrs (clientRxLimitsAttr != { }) {
      client.rx = clientRxLimitsAttr;
    };

  relayConfig = {
    enable_relay = true;
    http_bind_addr = cfg.httpBindAddr;
    enable_quic_addr_discovery = cfg.enableQuicAddrDiscovery;
    enable_metrics = cfg.enableMetrics;
    access =
      if cfg.allowedEndpointIds == [ ] then
        "everyone"
      else
        {
          allowlist = cfg.allowedEndpointIds;
        };
  }
  // lib.optionalAttrs cfg.enableMetrics {
    metrics_bind_addr = cfg.metricsBindAddr;
  }
  // lib.optionalAttrs (cfg.keyCacheCapacity != null) {
    key_cache_capacity = cfg.keyCacheCapacity;
  }
  // lib.optionalAttrs cfg.tls.enable {
    tls = tlsAttr;
  }
  // lib.optionalAttrs (limitsAttr != { }) {
    limits = limitsAttr;
  };

  configFile = toml.generate "iroh-relay.toml" relayConfig;
in
{
  options.onix.irohRelay = {
    enable = lib.mkEnableOption ''
      self-hosted `iroh-relay` service for roaming Onix fleet clients (zero
      Tailscale, zero third-party `n0.computer` relays)
    '';

    package = lib.mkPackageOption pkgs "iroh-relay" { };

    httpBindAddr = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1:3340";
      description = ''
        Local socket address (`host:port`) for `iroh-relay`'s plain HTTP relay
        endpoint. Defaults to loopback `127.0.0.1:3340` for TLS termination
        behind a reverse proxy, Caddy, or Cloudflare Tunnel.
      '';
    };

    stunPort = lib.mkOption {
      type = lib.types.port;
      default = 3478;
      description = ''
        Optional legacy STUN UDP port for firewall co-hosting. Note that
        `iroh-relay` 1.4.1 superseded built-in STUN with QUIC Address
        Discovery (`enableQuicAddrDiscovery` / `quicPort` UDP 7842), so this
        value is never emitted into `iroh-relay.toml`.
      '';
    };

    openStunFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Whether to open UDP `stunPort` in the host firewall when enabled.";
    };

    enableMetrics = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable the Prometheus metrics listener on `metricsBindAddr`.";
    };

    metricsBindAddr = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1:9095";
      description = ''
        Loopback or private socket address (`host:port`) for the `iroh-relay`
        Prometheus metrics server. Wildcard binds (`0.0.0.0` / `[::]`) are
        rejected by assertion.
      '';
    };

    publicRelayUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://relay.onix.computer";
      description = ''
        Canonical external URL advertised to roaming Onix fleet clients for
        this self-hosted relay (for example `https://relay.onix.computer`).
      '';
    };

    enableQuicAddrDiscovery = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Enable `iroh-relay`'s QUIC Address Discovery (QAD) UDP server
        (`enable_quic_addr_discovery` in `iroh-relay.toml`). Requires
        `onix.irohRelay.tls.enable = true`.
      '';
    };

    quicPort = lib.mkOption {
      type = lib.types.port;
      default = 7842;
      description = "UDP port for QUIC Address Discovery (`DEFAULT_RELAY_QUIC_PORT = 7842`).";
    };

    openQuicFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Whether to open UDP `quicPort` in the host firewall when QUIC Address Discovery is enabled.";
    };

    allowedEndpointIds = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Optional list of 64-character lowercase hex Ed25519 Iroh EndpointIds
        permitted to use this relay (`access.allowlist`). When empty, defaults
        to `access = "everyone"`.
      '';
    };

    keyCacheCapacity = lib.mkOption {
      type = lib.types.nullOr lib.types.ints.positive;
      default = null;
      description = "Optional key cache entry capacity (`key_cache_capacity`).";
    };

    tls = {
      enable = lib.mkEnableOption "native TLS termination inside `iroh-relay` (required for `enableQuicAddrDiscovery`)";

      certMode = lib.mkOption {
        type = lib.types.enum [
          "Manual"
          "Reloading"
          "LetsEncrypt"
        ];
        default = "Reloading";
        description = "Certificate loading mode (`tls.cert_mode`) supported by `iroh-relay` 1.4.1.";
      };

      httpsBindAddr = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional HTTPS socket address (`tls.https_bind_addr`).";
      };

      quicBindAddr = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional QUIC Address Discovery UDP socket address (`tls.quic_bind_addr`).";
      };

      hostname = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Hostnames for ACME issuance when `tls.certMode = \"LetsEncrypt\"`.";
      };

      certDir = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Certificate directory (`tls.cert_dir`). Defaults to `/var/lib/iroh-relay` in `LetsEncrypt` mode.";
      };

      manualCertPath = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "PEM certificate chain path (`tls.manual_cert_path`) for `Manual` or `Reloading` modes.";
      };

      manualKeyPath = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "PEM private key path (`tls.manual_key_path`) for `Manual` or `Reloading` modes.";
      };

      prodTls = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Use production Let's Encrypt ACME directory (`tls.prod_tls`) when `certMode = \"LetsEncrypt\"`.";
      };

      contact = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Contact email (`tls.contact`) required when `certMode = \"LetsEncrypt\"`.";
      };
    };

    limits = {
      acceptConnLimit = lib.mkOption {
        type = lib.types.nullOr (lib.types.either lib.types.ints.positive lib.types.float);
        default = null;
        description = "Optional new-connection accept rate limit (`limits.accept_conn_limit`).";
      };

      acceptConnBurst = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.positive;
        default = null;
        description = "Optional new-connection burst limit (`limits.accept_conn_burst`).";
      };

      clientRxBytesPerSecond = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.positive;
        default = null;
        description = "Optional per-client steady RX bytes/sec cap (`limits.client.rx.bytes_per_second`).";
      };

      clientRxMaxBurstBytes = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.positive;
        default = null;
        description = "Optional per-client RX burst cap (`limits.client.rx.max_burst_bytes`); requires `clientRxBytesPerSecond`.";
      };
    };

    configFile = lib.mkOption {
      type = lib.types.path;
      readOnly = true;
      default = configFile;
      description = "Generated `iroh-relay.toml` store path (read-only).";
    };
  };

  config = {
    assertions = [
      {
        assertion = !cfg.enable || !cfg.enableMetrics || !(isWildcardBind cfg.metricsBindAddr);
        message = "modules/iroh-relay: onix.irohRelay.metricsBindAddr must not bind to public wildcard 0.0.0.0 or [::] (got '${cfg.metricsBindAddr}')";
      }
      {
        assertion =
          !cfg.enable
          || (
            cfg.publicRelayUrl != ""
            && (lib.hasPrefix "https://" cfg.publicRelayUrl || lib.hasPrefix "http://" cfg.publicRelayUrl)
          );
        message = "modules/iroh-relay: onix.irohRelay.publicRelayUrl must be a non-empty http(s):// URL when enabled (got '${cfg.publicRelayUrl}')";
      }
      {
        assertion = !cfg.enable || cfg.httpBindAddr != "";
        message = "modules/iroh-relay: onix.irohRelay.httpBindAddr must be non-empty when enabled";
      }
      {
        assertion = !cfg.enable || !cfg.enableQuicAddrDiscovery || cfg.tls.enable;
        message = "modules/iroh-relay: onix.irohRelay.enableQuicAddrDiscovery requires onix.irohRelay.tls.enable = true (enforced by iroh-relay 1.4.1)";
      }
      {
        assertion =
          !cfg.enable
          || !cfg.tls.enable
          || cfg.tls.certMode != "LetsEncrypt"
          || (cfg.tls.hostname != [ ] && cfg.tls.contact != null && cfg.tls.contact != "");
        message = "modules/iroh-relay: onix.irohRelay.tls.certMode = \"LetsEncrypt\" requires non-empty tls.hostname and tls.contact";
      }
      {
        assertion =
          !cfg.enable
          || cfg.limits.clientRxMaxBurstBytes == null
          || cfg.limits.clientRxBytesPerSecond != null;
        message = "modules/iroh-relay: onix.irohRelay.limits.clientRxMaxBurstBytes requires clientRxBytesPerSecond";
      }
      {
        assertion =
          !cfg.enable || lib.all (id: builtins.match "^[0-9a-f]{64}$" id != null) cfg.allowedEndpointIds;
        message = "modules/iroh-relay: every entry in onix.irohRelay.allowedEndpointIds must be a 64-character lowercase hex Ed25519 EndpointId";
      }
    ];

    networking.firewall.allowedUDPPorts = lib.mkIf cfg.enable (
      lib.optional cfg.openStunFirewall cfg.stunPort
      ++ lib.optional (cfg.enableQuicAddrDiscovery && cfg.openQuicFirewall) cfg.quicPort
    );

    systemd.services.iroh-relay = lib.mkIf cfg.enable {
      description = "Self-hosted Iroh relay server (${cfg.publicRelayUrl})";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      restartTriggers = [ configFile ];

      serviceConfig = {
        Type = "simple";
        DynamicUser = true;
        ExecStart = "${lib.getExe cfg.package} --config-path ${configFile}";
        Restart = "on-failure";
        RestartSec = 5;
        KillSignal = "SIGTERM";
        TimeoutStopSec = "15s";

        # Systemd sandboxing and resource caps
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        LockPersonality = true;
        RestrictSUIDSGID = true;
        RestrictNamespaces = true;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
        ];
        SystemCallArchitectures = "native";
        CapabilityBoundingSet = "";
        AmbientCapabilities = "";
        UMask = "0077";
        MemoryMax = "256M";
      }
      // lib.optionalAttrs (cfg.tls.enable && cfg.tls.certMode == "LetsEncrypt") {
        StateDirectory = "iroh-relay";
        StateDirectoryMode = "0700";
      };
    };
  };
}
