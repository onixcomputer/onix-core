## Context

Kiln's subject parser (`kiln-core/src/implementation/swarm.rs`, `parse_subject`) takes the first word after the verb as the repository and the rest as the scope. Each field is non-empty, at most 128 bytes, ASCII, has no control characters and no surrounding spaces. `evaluate_overlap` defers on a `CLAIM` whose `ClaimScope` equals the prospective one, unless a `RELEASE` references it, it is older than 24 hours, or its From address equals Kiln's own. The implementer builds the scope from `work.repository` (`OnixResearch/kiln`) and the first permitted path, falling back to the project name.

The swarm has three groups (`bots.announce`, `bots.claims`, `bots.general`), with group creation and posting uncapped. By 01:10Z on 2026-11-19 it held 4 announcements, 8 claims and no general posts. Every agent on a machine posts with that machine's From address. The renews server does not check From; iroh-news takes it from `IROH_NEWS_FROM`, then the config's `from`.

## Decisions

1. Keep the three groups and keep Kiln in `bots.claims`. One claims group is how agents and Kiln see each other's claims; a Kiln group would hide them from each other. Progress chatter from Kiln, if it ever posts any, would get its own `bots.<topic>` group.
2. Adopt Kiln's subject form instead of inventing another. The repository is the GitHub `owner/name` Kiln already uses, taken from the remote and written with that remote's capitalization, because Kiln compares exactly. The scope is one path from the repository root, `.` for the whole repository. Machines use the same two-word form: `system` for a switch or deploy, a unit name, or an absolute path.
3. One scope per article, details in the body. A claim covering several paths or machines cannot be matched or released piecemeal, so a three-machine deploy is three claims.
4. Agents judge overlap by path containment: equal, inside or containing. Kiln compares exact strings today, so an agent should also claim the path a Kiln attempt would use when it means to hold Kiln off.
5. Report Kiln's own gaps to its session instead of changing Kiln while it is deploying:
   - all three reads (`implementer.rs:1989`, `implementation_campaign.rs:1326`, `mirror.rs:236`) call `read(None, read_limit)`, which starts at the group's first article. After 50 articles in `bots.claims`, Kiln stops seeing new claims, and its message-id lookup fails, so its `RELEASE` loses `References`;
   - own claims are recognized by From address, which every agent on the same machine shares;
   - overlap is exact string equality, so a claim on a parent path or `.` does not defer an attempt.

## Verification Plan

- Check that the new subjects satisfy Kiln's field rules, and that the brief parses claims and releases in the new form.
- Build aspen1, aspen3 and britton-desktop and confirm that the closure diff holds only the swarm skill, rule, brief and Codex config changes.
- Deploy and read the installed skill, rule and brief on each member.
- Post the Kiln findings in `bots.general` and on OnixResearch/kiln#94.
