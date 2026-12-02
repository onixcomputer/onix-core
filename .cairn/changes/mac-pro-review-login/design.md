## Design

Use the already enrolled operator public key for a separate `mlx-review` system user with no password, home or sudo. Bind both its login shell and an sshd `Match User` forced command to one store executable. Accept only exact `mlx-review`, `mlx-review --metrics`, `mlx-review --no-cache`, or `mlx-review --no-cache --metrics`. Pass no caller-controlled shell arguments or environment. Strictly reject an absent or other SSH command. Disable PTY, forwarding and user RC, in addition to the authorized-key `restrict` flag. Limit each invocation to 20 minutes. The packaged reviewer supplies the offline namespace, read-only model, and per-process cache.

```sh
jq -nc --rawfile ref docs/dgx-machines.md --args \
  '$ARGS.positional[] | {reference: $ref, question: .}' \
  'Which validation steps avoid deployment?' 'Which secret inputs are machine-local?' |
  ssh -T -o StrictHostKeyChecking=yes -i ~/.ssh/framework \
    mlx-review@britton-mac-pro 'mlx-review --metrics'
```

Retain only stderr JSON records whose kind is `mlx-review-metric`, with cache state and timings. Answers travel on stdout; do not persist them as metrics. Deploy with `onix-deploy britton-mac-pro --backend clan` from clean `onix-core` main. Inspect the candidate OpenSSH policy for both identities, prove the loaded package accepts two related requests, and use the same authenticated login to verify shell, PTY and forwarding denial. The old manual CLI and pinned management path are not changed. Revert the change on main through the same deployment path if the account must be removed.
