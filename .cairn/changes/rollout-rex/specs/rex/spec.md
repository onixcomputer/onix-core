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

### Requirement: Rex on the root-only Mac Pro

r[onix.rex.restricted-server] On the Mac Pro's Linux system, Rex MUST start at boot as a dedicated non-root system user and listen on an owner-only Unix socket. Existing SSH access policy MUST remain unchanged.

#### Scenario: Connect as the existing operator without running root terminals

- **GIVEN** the Mac Pro is booted into its root-only Linux configuration
- **WHEN** the operator connects to the Rex socket through the existing SSH login
- **THEN** the server accepts the connection and executes terminal commands as `rex`, not as root
