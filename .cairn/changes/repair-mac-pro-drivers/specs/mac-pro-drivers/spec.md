## ADDED Requirements

### Requirement: Invalidate all selected PCIe DART streams

r[onix.britton-mac-pro.dart-invalidation] The Mac Pro kernel MUST invalidate every selected T8110 DART stream, stopping on a hardware timeout and leaving DMA translation enabled.

#### Scenario: Invalidate more than one stream

- **GIVEN** a device stream map with multiple selected SIDs
- **WHEN** the DART driver invalidates the map
- **THEN** it sends an invalidation for each selected SID in order unless a hardware timeout stops the operation

### Requirement: Respect AQC113 receive filter allocation

r[onix.britton-mac-pro.aqc113-filters] The Mac Pro's AQC113 driver MUST preserve the station MAC's firmware-assigned slot and confine additional L2 filters to the remainder of that allocation.

#### Scenario: Reprogram filters on Apple AQC113

- **GIVEN** an AQC113 whose firmware allocates a nonzero filter base
- **WHEN** the driver updates its receive filters
- **THEN** it leaves the station MAC slot intact and uses at most the number of remaining slots

### Requirement: Use the native Bluetooth binding

r[onix.britton-mac-pro.bluetooth-board] The Mac Pro candidate MUST ship the J180d Bluetooth function through the normal Asahi stage-2 bundle and provide BlueZ without forcing the radio on at boot.

#### Scenario: Qualify Bluetooth locally

- **GIVEN** the candidate stage 2 can be rolled back and the vendor firmware is available
- **WHEN** m1n1 personalizes the J180d tree and the candidate boots
- **THEN** the Broadcom controller binds using the machine's calibration data and is available to BlueZ without replacing the USB management path
