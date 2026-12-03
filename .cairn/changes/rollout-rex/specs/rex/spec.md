## ADDED Requirements

### Requirement: Personal Rex server on Linux

r[onix.rex.personal-server] Each managed NixOS host with the `brittonr` account MUST provide the Rex CLI and start a personal Rex server at boot as that account. The server MUST remain available when SSH clients disconnect and MUST NOT open a Rex network listener.

#### Scenario: Connect using the existing operator login

- **GIVEN** a managed Linux host with the operator account and SSH access
- **WHEN** a Rex CLI connects over that account's SSH login
- **THEN** it lists sessions on the running personal server without starting a second server or exposing a port

### Requirement: Rex on the MacBook Air

r[onix.rex.mac-server] The managed MacBook Air MUST provide the Rex CLI and keep a personal Rex server running as the primary user independently of the GUI login. The native client MUST be installed from Superlogical's macOS release when the host is reachable.

#### Scenario: Connect without a GUI login

- **GIVEN** the MacBook Air is booted with no user logged into the desktop
- **WHEN** the operator queries the Rex server through the existing SSH login
- **THEN** the CLI reaches the server started by launchd
