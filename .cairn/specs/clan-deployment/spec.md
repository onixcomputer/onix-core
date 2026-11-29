# Clan Deployment Specification

## Purpose

Defines supported configuration and verification requirements for Clan deployment.

## Requirements

### Requirement: Shared initrd SSH uses supported systemd configuration

r[onix.clan_deploy.initrd.ssh] The shared initrd SSH tag MUST configure networking and SSH for the mandatory systemd initrd without defining the removed `boot.initrd.systemd.enable` selector. Its port, generated host keys, root authorized keys, and suppressed units MUST remain unchanged.

#### Scenario: Current desktop system evaluation

r[onix.clan_deploy.initrd.evaluation]
- GIVEN a machine imports the shared initrd SSH or desktop greeter tag
- WHEN its configuration is evaluated with the pinned nixpkgs
- THEN the configuration does not fail assertions for the removed initrd selector or verbosity options
- AND initrd SSH remains configured on port 2222 where enabled

#### Scenario: Desktop deployment verification

r[onix.clan_deploy.initrd.deployment]
- GIVEN the removed option definitions have been deleted
- WHEN the intended desktop Clan deployment is retried
- THEN it passes the reported removed-option assertions
- AND the deployment result is recorded without rebooting the machine

### Requirement: Desktop tags preserve supported quiet boot settings

r[onix.clan_deploy.initrd.quiet] Greeter and COSMIC tags MUST preserve Plymouth and their quiet kernel parameters without defining the removed `boot.initrd.verbose` option.

#### Scenario: Quiet graphical startup

r[onix.clan_deploy.initrd.quiet.parameters]
- GIVEN either desktop tag is evaluated
- WHEN its boot settings are inspected
- THEN Plymouth remains enabled
- AND the evaluated kernel parameters retain `splash` and `loglevel=0`
