## Why

The qualified MLX reviewer runs unprivileged but the Mac Pro only accepts operator SSH as root. Reviewing a repository should not require a management session.

## What Changes

- Pin the `onixpkgs` revision exporting `mlx-review`.
- Give the existing SSH key a dedicated Mac Pro login restricted to the pinned reviewer.
- Validate a Clan switch, positive review requests and negative SSH access, without exposing a new listener or routing traffic to the Mac.

## Impact

The Mac Pro's existing sshd gains one non-root identity. Root SSH, host keys, kernel, and management networking retain their existing settings. No other machine gets the login.
