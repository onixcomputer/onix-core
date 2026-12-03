## ADDED Requirements

### Requirement: Opt-in Zstandard QCOW2 conversion on the Mac Pro

r[onix.britton-mac-pro.qcow2-zstd] The Mac Pro MUST expose the locked native `qemu-img` and a 128 KiB Zstandard QCOW2 option file. The qualified offline path MUST reduce elapsed and CPU time within the restore, allocation and memory bounds, and preserve the original image and complete sparse raw round trip. It MUST NOT replace a default command or service or change host boot policy.

#### Scenario: Compress an offline sparse image to a separate archive

- **GIVEN** a trusted offline sparse raw file, a fresh output path and a Zstandard-capable reader
- **WHEN** the operator selects the qualified QCOW2 preset and verifies the new image
- **THEN** the standalone archive passes consistency checks and decodes to the original virtual size and complete digest within the measured bounds
