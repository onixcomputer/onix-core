## Why

Decoding large Base64 artifact streams need not occupy a whole Apple core for as long as the generic coreutils path. The locked native simdutf tool has a measured ARM64 vector decode path.

## What changes

Expose only an opt-in CLI link on the Mac Pro for decoding standard padded Base64 to binary. Existing commands, encoding, decoding policy, services and hardware defaults remain unchanged.
