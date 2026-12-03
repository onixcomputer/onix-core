## Operator use

```bash
mac-pro-ssh-aes backup-peer 'cat -- /srv/backups/bundle.tar' > bundle.tar
```

Run on `britton-mac-pro` against a peer that offers `aes256-gcm@openssh.com`. OpenSSH still handles the connection, normal client configuration, authentication and host-key checking. An existing multiplexed connection keeps its negotiated cipher; pass `-o ControlPath=none` to make a new connection. Use ordinary `ssh` for peers without AES-256-GCM. The launcher does not affect incoming SSH or Clan deploys.

## Qualification

Run four rotated 768 MiB downloads per arm with fresh SSH connections in a private loopback namespace. Disable compression. Verify both directions negotiate the selected AEAD, compare complete stream digests and sum client and server CPU using the test service's cgroup. On the exact candidate and after activation, require at least 25% lower median wall time and 25% lower median CPU time than stock SSH, with pinned host keys still enforced. This isolates SSH transport on the Mac Pro; it does not predict gains through a link, disk or peer bottleneck.
