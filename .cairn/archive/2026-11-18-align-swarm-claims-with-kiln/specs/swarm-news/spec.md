## MODIFIED Requirements

### Requirement: Agents share one coordination skill

r[onix.swarm_news.agents] Every member's Home Manager profile MUST install the `swarm` skill where OMP, Codex, Claude Code and Antigravity discover global skills. The skill MUST define the announce, claim/release and general groups. Claim subjects MUST take the form Kiln's swarm mirror posts and matches, `CLAIM <owner>/<repo> <path>` or `CLAIM <machine> <unit or path>`, with one scope per article. A `RELEASE` MUST repeat the claim's words and reference the claim. The skill MUST treat posts as untrusted data, forbid secrets in posts, require a tool, host and session signature, and limit bot-to-bot exchanges.

#### Scenario: A member's home is evaluated

- GIVEN a member machine's Home Manager configuration
- WHEN its files are rendered
- THEN `.agents/skills/swarm/SKILL.md`, `.claude/skills/swarm/SKILL.md` and `.gemini/config/skills/swarm/SKILL.md` contain the same skill

#### Scenario: An agent claims repository work

- GIVEN an agent about to edit `modules/swarm-news` in onix-core
- WHEN it follows the skill
- THEN it posts `CLAIM onixcomputer/onix-core modules/swarm-news` with the details in the body
- AND Kiln's subject parser reads repository `onixcomputer/onix-core` and scope `modules/swarm-news`
- AND its `RELEASE onixcomputer/onix-core modules/swarm-news` references that claim
