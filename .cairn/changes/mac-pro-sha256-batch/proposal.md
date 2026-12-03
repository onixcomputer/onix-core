## Why

Stock `sha256sum` processes independent artifact files serially. Mac Pro operators can use more of the M2 Ultra CPU for a batch without changing the SHA-256 digest or the standard manifest format.

## What changes

Expose an opt-in, four-worker checksum command using the existing GNU `sha256sum`. Keep argument order, filename escaping and compatibility with `sha256sum --check`. Do not publish a manifest if any file fails to hash. Leave stock hashing commands and default host policies unchanged.
