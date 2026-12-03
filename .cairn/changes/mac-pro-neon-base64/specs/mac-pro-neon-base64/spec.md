## ADDED Requirements

### Requirement: Opt-in native Base64 decode on the Mac Pro

r[onix.britton-mac-pro.neon-base64] The Mac Pro MUST expose the pinned AArch64 simdutf CLI at `/etc/mac-pro-fastbase64` without replacing stock `base64` or changing system policy. On qualified standard padded inputs, decode MUST reproduce the exact binary bytes within the recorded time, CPU and RSS bounds on the physical ARM64 path.

#### Scenario: Decode a local Base64 artifact

- **GIVEN** a valid standard Base64 stream, either unwrapped or LF-wrapped
- **WHEN** the operator uses the installed command in decode mode
- **THEN** the complete binary output matches the original input to encoding
