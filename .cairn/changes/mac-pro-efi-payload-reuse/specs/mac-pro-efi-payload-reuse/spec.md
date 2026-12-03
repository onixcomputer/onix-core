## ADDED Requirements

### Requirement: Preserve identical Mac Pro EFI images during a generation switch

r[onix.britton-mac-pro.efi-payload-reuse] The Mac Pro MUST skip copying each inactive-slot image only when its bytes match the candidate image. A missing or different image MUST be staged successfully before the new GRUB menu is published. Slot alternation and the current and rescue payloads MUST remain protected.

#### Scenario: Switch a userspace-only generation

- **GIVEN** the inactive slot already contains the candidate kernel and initrd bytes
- **WHEN** Clan installs the next generation on the verified EFI partition
- **THEN** the menu selects the new generation in the inactive slot without rewriting either image
- **AND** the prior slot and rescue payloads remain intact
