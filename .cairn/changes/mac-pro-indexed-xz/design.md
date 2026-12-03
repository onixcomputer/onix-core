## Operator use

Create an indexed archive from a trusted tarball, then send a single exact member to stdout:

```bash
(set -o noclobber; pixz -p 4 -6 < bundle.tar > bundle.tpxz)
(set -o pipefail; pixz -p 4 -x path/to/member < bundle.tpxz | tar -xOf - -- path/to/member)
```

Keep input redirection so the indexed archive stays seekable and the originals are preserved. `pixz -x` matches prefixes; the `tar` selector chooses the exact path. Fast extraction needs an index created by `pixz`; ordinary `.tar.xz` workflows remain unchanged. See the [pixz manual](https://manpages.debian.org/trixie/pixz/pixz.1.en.html).

## Qualification

Archive the deployed Apple kernel image, systemd and FFmpeg command in a deterministic GNU tar. In the existing performance slice, compare four-worker indexed extraction with `xz -T4` and GNU tar on the same tmpfs archive. Require matching member bytes and at least 2× speed for each selected member, byte-exact full restoration with pixz, and a matching full member listing with stock xz and tar. Repeat through the installed profile after the gated Clan switch, preserving stock commands, boot and management inputs.
