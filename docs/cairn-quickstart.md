# Cairn quickstart

This repo uses native Cairn lifecycle artifacts under `.cairn/`; do not create or update OpenSpec artifacts for normal change work. Validate with the local Cairn source policy bundle from `/home/brittonr/git/OnixResearch/cairn`, which should authenticate to the canonical project `https://github.com/OnixResearch/cairn` via SSH remote `git@github.com:OnixResearch/cairn.git`.

```bash
CAIRN_SOURCE=/home/brittonr/git/OnixResearch/cairn
CAIRN_POLICY="$CAIRN_SOURCE/cairn-policy/generated/cairn-policy.json"

nix run "path:$CAIRN_SOURCE#cairn" -- validate --root . --policy "$CAIRN_POLICY"
```

Use the canonical source directory above: `/home/brittonr/git/cairn` is a symlink rejected by `nix run path:` and the Cairn policy loader.

## Close out a completed change

1. Finish the change's tasks and run its `cairn gate tasks` gate with the explicit root and policy above.
2. Apply its ADDED, MODIFIED, and REMOVED requirement blocks to `.cairn/specs/<capability>/spec.md`. `cairn archive` does not merge specification deltas.
3. Run `cairn archive <change> --execute --root . --policy "$CAIRN_POLICY"` to move the completed package out of `.cairn/changes/`, retaining its verification evidence.
4. If the archive is named `1970-01-01-<change>`, rename it to the actual archive date. Repoint any links that named the old active-change path.
5. Run the validation command above after the move.

Archive only changes whose acceptance criteria are complete. Preserve any recorded deployment blockers; completing a targeted repair does not imply that the full system deployed successfully.
