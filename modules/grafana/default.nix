{ schema }:
{ lib, ... }:
let
  mkSettings = import ../../lib/mk-settings.nix { inherit lib; };
in
{
  _class = "clan.service";
  manifest = {
    name = "grafana";
    readme = "Grafana visualization platform for metrics and logs dashboards";
  };

  # Define available roles
  roles = {
    # Grafana server role
    server = {
      description = "Grafana visualization server for metrics and logs dashboards";
      interface = mkSettings.mkInterface schema.server;

      perInstance =
        { extendSettings, ... }:
        {
          nixosModule =
            {
              config,
              lib,
              ...
            }:
            let
              # Get the extended settings
              settings = extendSettings { };

              inherit (settings)
                enablePrometheusIntegration
                additionalDatasources
                dashboards
                notifiers
                ;

              prometheusUrl =
                if settings.prometheusUrl != null then settings.prometheusUrl else "http://localhost:9090";

              # Remove clan-specific options before passing to services.grafana
              grafanaConfig = builtins.removeAttrs settings [
                "enablePrometheusIntegration"
                "prometheusUrl"
                "additionalDatasources"
                "dashboards"
                "notifiers"
              ];

              # Use clan vars for secrets
              adminPasswordFile = config.clan.core.vars.generators.grafana.files.admin_password.path;
              secretKeyFile = config.clan.core.vars.generators.grafana.files.secret_key.path;

              # Prometheus datasource configuration
              prometheusDatasource = {
                name = "Prometheus";
                type = "prometheus";
                access = "proxy";
                url = prometheusUrl;
                isDefault = true;
                jsonData = {
                  timeInterval = "5s";
                };
              };

              # Combine all datasources: Prometheus + manual additions
              allDatasources =
                (if enablePrometheusIntegration then [ prometheusDatasource ] else [ ]) ++ additionalDatasources;

            in
            {
              # Enable Grafana with the freeform configuration
              services.grafana = lib.mkMerge [
                {
                  enable = true;
                  settings = {
                    security = {
                      admin_password = "$__file{${adminPasswordFile}}";
                      secret_key = "$__file{${secretKeyFile}}";
                    };
                  };
                }
                grafanaConfig
                {
                  # Configure datasources if any
                  provision =
                    lib.mkIf
                      (allDatasources != [ ] || dashboards != [ ] || notifiers != [ ] || enablePrometheusIntegration)
                      {
                        enable = true;

                        datasources.settings = lib.mkIf (allDatasources != [ ]) {
                          apiVersion = 1;
                          datasources = allDatasources;
                          deleteDatasources = [ ];
                        };

                        dashboards.settings =
                          let
                            userDashboards =
                              if dashboards != [ ] then
                                {
                                  apiVersion = 1;
                                  providers = dashboards;
                                }
                              else
                                null;
                            defaultDashboards = null;
                          in
                          if userDashboards != null && defaultDashboards != null then
                            userDashboards // { providers = userDashboards.providers ++ defaultDashboards.providers; }
                          else if userDashboards != null then
                            userDashboards
                          else if defaultDashboards != null then
                            defaultDashboards
                          else
                            null;

                        notifiers = lib.mkIf (notifiers != [ ]) notifiers;
                      };
                }
              ];

              # r[impl onix.network.tailnet_only_services]
              # Grafana is reached over the tailnet. `allowedTCPPorts` would also
              # open it on every LAN and Wi-Fi interface the host joins.
              networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
                config.services.grafana.settings.server.http_port
              ];

              # Ensure grafana user can read certificates if HTTPS is enabled
              users.users.grafana =
                lib.mkIf (config.services.grafana.settings.server.protocol or "http" == "https")
                  {
                    extraGroups = [ "nginx" ]; # Adjust based on your cert setup
                  };
            };
        };
    };
  };

  # Common configuration for all machines in this service
  perMachine = _: {
    nixosModule =
      { pkgs, ... }:
      let
        grafanaPackage = import ./package.nix { inherit lib pkgs; };
      in
      {
        services.grafana.package = grafanaPackage;

        # Ensure the repaired Grafana package is available.
        environment.systemPackages = [ grafanaPackage ];

        # Create vars generator for Grafana secrets
        clan.core.vars.generators.grafana = {
          files.admin_password = {
            owner = "grafana";
            group = "grafana";
            mode = "0400";
          };
          files.secret_key = {
            owner = "grafana";
            group = "grafana";
            mode = "0400";
          };
          runtimeInputs = [ pkgs.coreutils ];
          prompts.admin_password = {
            description = "Grafana admin password";
            type = "hidden";
            persist = true;
          };
          script = ''
            cat "$prompts"/admin_password > "$out"/admin_password
            # Generate a random secret key if not provided
            if [ ! -f "$out"/secret_key ]; then
              dd if=/dev/urandom bs=32 count=1 2>/dev/null | base64 > "$out"/secret_key
            fi
          '';
        };
      };
  };
}
