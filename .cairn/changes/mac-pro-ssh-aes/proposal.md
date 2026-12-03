## Why

The M2 Ultra has ARM AES and PMULL instructions. A 768 MiB loopback SSH download used much less wall time and CPU with AES-256-GCM than with the existing ChaCha20-Poly1305 default. A separate launcher makes that path available when SSH encryption is the bottleneck, without changing ordinary SSH negotiation.

## What changes

Add `mac-pro-ssh-aes` to `britton-mac-pro` only. It uses the installed OpenSSH client with AES-256-GCM selected for new connections. Leave the SSH server, stock client and Clan management path unchanged.
