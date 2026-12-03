## ADDED Requirements

### Requirement: Verified parallel lossless audio encoding on the Mac Pro

r[onix.britton-mac-pro.parallel-flac] The Mac Pro MUST expose the locked native `flac` and `metaflac` tools. An explicit two-worker verified encode MUST meet the qualified time and resource gates with correct, losslessly decoded samples and stream metadata. Existing media tools and encoder defaults MUST remain unchanged.

#### Scenario: Encode a large PCM fixture

- **GIVEN** a readable WAV input and a new destination
- **WHEN** an operator encodes with `flac -8 --verify --threads=2`
- **THEN** the output decodes to the original PCM, preserves the stream geometry, and meets the qualification gates

#### Scenario: Avoid replacing an archive

- **GIVEN** an existing destination and an invocation without `--force`
- **WHEN** the operator requests an encode to that path
- **THEN** the command rejects the operation and leaves both files intact
