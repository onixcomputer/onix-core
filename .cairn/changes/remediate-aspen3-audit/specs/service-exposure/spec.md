## ADDED Requirements

### Requirement: Unauthenticated service ports stay on the tailnet

r[onix.network.tailnet_only_services] The Grafana, Loki and Prometheus server roles, the Prometheus exporter role and the Lemonade API MUST open their TCP ports only on the Tailscale interface. They MUST NOT add these ports to the global firewall allow list, which applies to every LAN and Wi-Fi interface. Lemonade's llama.cpp RPC worker port MAY stay in the global list, because RPC workers bind the selected cluster network.

#### Scenario: A LAN peer is refused

- GIVEN a host running Loki, Prometheus or the Lemonade API is attached to a LAN
- WHEN a peer on that LAN connects to the service port
- THEN the nftables input chain drops the connection

#### Scenario: A tailnet peer is served

- GIVEN the same host
- WHEN a tailnet peer connects to the service port through `tailscale0`
- THEN the connection is accepted
