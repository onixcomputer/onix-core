## Why

FFmpeg's native BWDIF produces field-rate previews from interlaced footage. On the Mac Pro its automatic thread placement can be slower than a four-thread filter pool on one performance bank. The physical Vulkan alternative did not meet the CPU or fidelity gates.

## Scope

Expose one opt-in Mac-only preset, using the existing native FFmpeg and documented affinity. Do not change the default filter, decoder, encoder, rendering path, or system CPU policy.
