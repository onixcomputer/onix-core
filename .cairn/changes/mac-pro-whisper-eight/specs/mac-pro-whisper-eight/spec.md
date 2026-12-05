## MODIFIED Requirements

### Requirement: Opt-in CPU banks for paired local speech transcription

r[onix.britton-mac-pro.whisper-cpu-banks] The Mac Pro MUST expose the locked native Whisper CLI and a CPU-only preset for two independent eight-thread transcriptions. Both jobs MUST match the timed transcript of the matched serial controls within the measured wall, CPU and memory bounds. The change MUST NOT run a service, install models or change existing command or host defaults.

#### Scenario: Transcribe two trusted local clips on separate core banks

- **GIVEN** a supported local English-only model, two independent recordings and the two Avalanche banks
- **WHEN** the operator invokes the documented CPU pair
- **THEN** both canonical text and timestamp receipts match the serial controls within the qualified resource and completion bounds
