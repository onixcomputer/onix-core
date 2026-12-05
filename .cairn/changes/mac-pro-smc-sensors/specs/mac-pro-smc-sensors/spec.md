## ADDED Requirements

### Requirement: Expose qualified SMC sensors

r[onix.britton-mac-pro.smc-sensors] The Mac Pro MUST describe SMC sensor keys in the J180d device tree only after their key existence, type, and values have been observed on the machine, starting with the two fans. It MUST NOT change fan control modes or add guessed temperature mappings.

#### Scenario: Fans appear in hwmon

- **GIVEN** the generation with the fan nodes is booted
- **WHEN** an operator lists the macsmc hwmon channels
- **THEN** the two fan inputs report their actual speeds and the min/max limits
