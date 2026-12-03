# Roll out Rex across the managed fleet

## Why

Rex sessions should remain available between SSH and app connections. The operator should not need to start a server by hand on each host or use a separate user account on machines that already have a personal operator account.

## Scope

Pin the official Rex CLI and server once for x86-64 and ARM64 Linux and Apple Silicon macOS. Run a persistent local-socket server on each enrolled host, under the existing operator account where one exists. Use existing SSH authentication for remote access. On macOS, install the native Rex client from the signed vendor distribution when the machine is reachable. Linux gets the CLI; there is no native Linux client release.

## Non-goals

No new network listeners, firewall rules, logins, or replacement of the existing terminal multiplexer. No reboots or unrelated application changes.
