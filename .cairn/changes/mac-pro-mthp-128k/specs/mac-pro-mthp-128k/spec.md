## ADDED Requirements

### Requirement: Allow 128 KiB folios for explicitly advised dense memory

r[onix.britton-mac-pro.mthp-128k] The Mac Pro MUST offer a disabled-by-default service that permits 128 KiB anonymous folios on `MADV_HUGEPAGE` mappings. It MUST leave unhinted mappings and other THP policies unchanged and restore the prior 128 KiB policy on stop when it still owns that setting.

#### Scenario: Run a dense advised heap workload

- **GIVEN** the Mac Pro's qualified 16 KiB kernel with 128 KiB folios disabled
- **WHEN** an operator starts the service and a dense advised mapping faults in
- **THEN** the mapping uses 128 KiB folios and meets the first-touch and total-work gates with matching data

#### Scenario: Return to normal policy

- **GIVEN** an active service and no intervening policy change
- **WHEN** the operator stops the service
- **THEN** the setting returns to `never` without changing other page-size controls
