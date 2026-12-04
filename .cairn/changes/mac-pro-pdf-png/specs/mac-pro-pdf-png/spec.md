## ADDED Requirements

### Requirement: Opt-in full-page PDF rasterization on the Mac Pro

r[onix.britton-mac-pro.pdf-png] The Mac Pro MUST expose an unprivileged command that renders a trusted local PDF to numbered 600 dpi RGB PNGs using at most two concurrent full-page workers. The pages MUST match MuPDF's full-page pixel reference within the qualified resource, elapsed and output-size bounds. The command MUST preserve the source and create a fresh output directory without changing global defaults.

#### Scenario: Render a trusted multi-page PDF

- **GIVEN** an unencrypted local PDF and a writable working directory
- **WHEN** the operator runs the opt-in command
- **THEN** only a successful run reports the new output directory, and its numbered PNGs preserve the decoded pixels and resolution of the full-page reference
