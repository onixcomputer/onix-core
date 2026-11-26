## ADDED Requirements

### Requirement: Bootvine source is explicit and isolated

r[onix.bootvine.source] Bootvine MUST use the pinned upstream flake at `a7e33b453a82ecfe9e98d060008b3b20b6924f62`, MUST follow the repository nixpkgs and rust-overlay inputs, and MUST NOT move existing lock nodes when added.

#### Scenario: Bootvine is added to the flake

- GIVEN the existing locked repository inputs
- WHEN Bootvine is added
- THEN its source and dependencies are locked
- AND all pre-existing input revisions remain unchanged

### Requirement: Bootvine defaults follow the shared greeter scope

r[onix.bootvine.scope] The shared greeter tag MUST enable Bootvine by default for britton-desktop, aspen3, bonsai, and britton-fw, preserve their greetd login/session configuration, and MUST NOT enable it for machines without that tag or Darwin.

#### Scenario: A greeter machine is evaluated

- GIVEN a machine with the greeter tag
- WHEN its boot configuration is evaluated
- THEN Bootvine is enabled and Plymouth is not enabled by that tag
- AND its existing greetd session command is preserved

#### Scenario: A machine has no greeter tag

- GIVEN a headless, native Spark, or Darwin machine without the greeter tag
- WHEN its configuration is evaluated
- THEN this change does not enable Bootvine

### Requirement: Bootvine uses upstream boot and shutdown lifecycle integration

r[onix.bootvine.lifecycle] Enabled machines MUST use the upstream module and package for stage-2 startup, systemd-initrd startup, switch-root continuity, and shutdown display without local duplicate units or an automatic production deployment.

#### Scenario: Bootvine lifecycle configuration is evaluated

- GIVEN the pinned upstream module is enabled
- WHEN systemd and initrd units are rendered
- THEN the boot unit is wanted by sysinit.target in both environments
- AND the shutdown unit is wanted by shutdown.target
- AND the initrd includes the Bootvine executable

#### Scenario: Configuration is added without deployment

- GIVEN the user requests adding Bootvine
- WHEN the repository change is completed
- THEN no running production boot services are switched and no machine is rebooted
- AND any boot/console runtime verification uses the isolated upstream VM scenario
