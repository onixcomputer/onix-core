# Aspen Direct-Stream LAN Specification Delta

## Purpose

Admit Aspen's direct-stream qualification port between the named LAN hosts declaratively, without exposing it on the tailnet, WAN or local bridges.

## ADDED Requirements

### Requirement: Direct-stream port is admitted from the LAN on LAN interfaces only

r[onix.aspen_direct_stream.lan.grant] A host carrying the `aspen-direct-stream` tag MUST accept IPv4 UDP to the policy port from the policy LAN subnet only on that host's declared LAN interfaces, and MUST NOT open the port on any other interface or for IPv6.

#### Scenario: Tagged host renders an interface-pinned grant

r[onix.aspen_direct_stream.lan.grant.rule]
- GIVEN aspen1, aspen3 or britton-desktop carries the `aspen-direct-stream` tag
- WHEN its NixOS configuration is evaluated
- THEN `networking.firewall.extraInputRules` contains one rule matching its declared LAN interfaces, `ip saddr 192.168.1.0/24` and `udp dport 47923`
- AND the port is absent from global and `tailscale0` port lists

### Requirement: Direct-stream policy is complete and symmetric

r[onix.aspen_direct_stream.lan.policy] Every tagged host MUST declare its LAN interfaces and peers in `inventory/tags/aspen-direct-stream.json`, and every peer of a host MUST list that host as a peer.

#### Scenario: Missing or one-sided peer fails evaluation

r[onix.aspen_direct_stream.lan.policy.assert]
- GIVEN a tagged host lacks interfaces or peers, or names a peer that does not name it back
- WHEN its NixOS configuration is evaluated
- THEN an assertion fails naming the host and the policy file
