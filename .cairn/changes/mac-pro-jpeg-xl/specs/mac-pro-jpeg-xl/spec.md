## ADDED Requirements

### Requirement: Reversible JPEG compaction on disjoint Mac Pro P-core banks

r[onix.britton-mac-pro.jpeg-xl] The Mac Pro MUST provide opt-in JPEG XL packing onto either existing P-core bank and strict JPEG reconstruction. Qualified paired packing MUST use less process CPU time than automatic workers within the documented elapsed-time, memory, and size bounds. Restoration MUST reproduce the input JPEG byte-for-byte and fail when exact reconstruction is unavailable. Existing commands, CPU controls, and graphics defaults MUST remain unchanged.

#### Scenario: Compact two JPEGs concurrently

- **GIVEN** two readable JPEGs and both performance-core banks available
- **WHEN** the operator packs one file on each bank and later restores the two JPEG XL streams
- **THEN** the pair stays within the qualification bounds and both restored JPEGs match their original bytes
