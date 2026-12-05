## Why

The JPEG XL paths were not part of the clamp sweep. With the 1024 floor a 24MP pack finishes in 73% of its previous wall with half the CPU, restore in 66% with exact reconstruction, and the paired packer in 74% with 28% less CPU.

## What Changes

- Wrap `mac-pro-jpeg-xl` pack and restore and `mac-pro-jpeg-xl-pair` in `uclampset -m 1024`.
- Effort, worker counts, bank selection and validation are untouched.

## Impact

- Affected specs: banked JPEG XL and paired JPEG XL pack.
- Archiving and restoring stills get the clamped savings.
