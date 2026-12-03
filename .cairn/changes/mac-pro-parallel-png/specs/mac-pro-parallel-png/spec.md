## ADDED Requirements

### Requirement: Opt-in parallel 16-bit grayscale PNG compaction

r[onix.britton-mac-pro.parallel-png] The Mac Pro MUST expose the locked native Oxipng command under `/etc/mac-pro-oxipng` and a documented two-worker recipe for static 16-bit grayscale batches. The qualified recipe MUST improve elapsed time within the CPU, memory and size limits while preserving decoded samples, bit depth, tested metadata and the original files. It MUST NOT replace any encoder or change host scheduling defaults.

#### Scenario: Compact a pair of 16-bit grayscale PNGs

- **GIVEN** two supported images with distinct basenames and a fresh output directory
- **WHEN** an operator invokes the bounded recipe on the Avalanche CPU bank
- **THEN** both copies retain their 16-bit samples, gamma, density and text chunks within the qualified elapsed-time and size limits, and the input files remain byte-identical
