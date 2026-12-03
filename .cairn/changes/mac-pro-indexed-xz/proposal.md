## Why

Extracting one member from a compressed tarball with stock xz and tar can require a full decode. An indexed XZ tar lets the Mac Pro's performance cores decode just the blocks that contain the requested member.

## What changes

Expose the pinned AArch64 `pixz` package. Indexed archives are opt-in; stock xz, tar, archive defaults and CPU settings are unchanged.
