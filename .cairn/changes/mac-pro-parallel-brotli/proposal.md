## Why

Brotli encodes one asset per CPU thread. Independent web assets or binary bundles can use different cores on the Mac Pro and finish sooner without changing their compressed bytes.

## What changes

Expose the locked native Brotli CLI at `/etc/mac-pro-brotli` on the Mac Pro and document two concurrent quality-5 jobs. Do not change any serving stack, default encoding, profile command or service.
