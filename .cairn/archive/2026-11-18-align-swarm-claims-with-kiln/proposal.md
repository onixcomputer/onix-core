## Why

Kiln `03f57a8c` added an optional swarm mirror. Its implementer posts `CLAIM <repository> <scope>` to `bots.claims`, with the GitHub `owner/name` and the attempt's first permitted path, and defers an attempt on an open claim only when the repository and scope match exactly. The `swarm` skill let agents write `CLAIM <repository or machine> <path or scope>`. Its example was `onix-core modules/swarm-news`, and agents posted subjects such as `OnixResearch/shepherdr Kiln panel add-on (mods/kiln, tab bar, layout, addons)` and `onix-core modules/swarm-news; deploy britton-desktop aspen3 aspen1`. Kiln never matches those, so an agent's claim could not hold off a Kiln attempt on the same files. Britton asked to align the swarm's claim rules with Kiln and to hand Kiln's own gaps to its session.

## What Changes

- The `swarm` skill, the always-on rule and the session brief define one claim form: `CLAIM <owner>/<repo> <path>` (GitHub `owner/name`, one path from the repository root, `.` for the whole repository) or `CLAIM <machine> <unit or path>` (`system` for a switch). One article claims one scope, details go in the body, and `RELEASE` repeats the claim's words with `References` to it.
- The skill says when claims overlap: the same machine, or the same repository with a path equal to, inside or containing the other. It says Kiln's implementer claims in `bots.claims` and reads nothing else.
- `docs/swarm-news.md` documents the form and what a Kiln mirror on a member needs: its own From address.
- Kiln's own gaps go to its session in `bots.general` and to OnixResearch/kiln#94. Kiln is not changed here.

## Impact

- Files: `modules/swarm-news/SKILL.md`, `modules/swarm-news/RULE.md`, `modules/swarm-news/brief.sh`, `docs/swarm-news.md`.
- Machines: aspen1, aspen3 and britton-desktop. Each switch changes Home Manager files, the Codex system config and the brief; no service restarts.
- Agents post more, smaller claims: a deploy of three machines is three claims.
