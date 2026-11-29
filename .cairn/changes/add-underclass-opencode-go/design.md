## Context

The britton-desktop Underclass pool holds three Codex subscriptions and serves OMP on britton-desktop, OMP on aspen3 through its SSH tunnel, and the Mesh-LLM gateway. The user's OMP credential store holds three OpenCode Go keys: one older `sk-` key that the gateway reports as `api_key_expired`, and two `oc_sk_` Console keys for different workspaces. On 2026-10-29 the usage API reported one workspace's monthly allowance and the other's weekly and monthly allowances as spent.

Observed gateway contract (`https://opencode.ai/inference/go`, Bearer key):

- `GET /v1/models` lists 28 ids with no names or limits. `GET /v1/usage` returns `rolling`, `weekly` and `monthly` windows with `percent`, `status` (`ok` or `rate-limited`) and `resetsAt`.
- `/openai/v1/chat/completions` and `/openai/v1/responses` serve every listed text model, streaming included, with chat usage in the final chunk when `stream_options.include_usage` is set.
- A request without `x-opencode-session` answers 400 `MissingSessionID`.
- A spent allowance answers 429 `GoUsageLimitError` with `Retry-After` (286163 s for the weekly window). With Extra Usage on and no balance it answers 402 `Insufficient account funds`. The free `beam-free` model kept answering on both workspaces; `iceman-contributor-free` answers 400 until the workspace allows training on request data.

## Decisions

### Carry an upstream-style commit as a patch on the locked input

**Choice:** Develop the backend as one commit on the locked Underclass revision `c58a9728` in a local upstream checkout, with its ADR 0027, README, unit, end-to-end and Hegel property tests, and carry it as `pkgs/underclass/opencode-go-backend.patch`. `pkgs/underclass/default.nix` applies it to the flake input's package; `flake-outputs/tools.nix` exports that package and the llm-agents module runs it as `services.underclass.package`.

**Rationale:** Upstream has no OpenCode Go backend, and `tenstorrent-compat` already sets the precedent for patching a flake input inside `pkgs/`. The upstream-style commit keeps the change reviewable and upstreamable. The patch does not touch `Cargo.lock`, so the input's vendored dependencies stay valid. Upstream `main` (`d7a0ccf2`) conflicts in the admin UI and API, so moving the input requires a rebase.

**Superseded (2026-10-29)** by *Track the brittonr/underclass fork* below.

### Namespace the OpenCode Go catalog

**Choice:** Catalog OpenCode Go models as `opencode-go/<id>` and strip the namespace before forwarding.

**Rationale:** OpenCode Go serves `gpt-6-luna` and `gpt-5.6-luna`, which the Codex catalog also holds. Underclass merges duplicate `/v1/models` ids by the larger context window, so the OpenCode Go entries (1.05M context) would take over `owned_by`, and both the OMP provider and the mesh gateway, which select `underclass-codex`, would lose the Codex models. Shared ids would also mix the Codex and OpenCode Go accounts in one flat pool. The namespace keeps routing catalog-driven and leaves every existing entry unchanged.

### Cool the refused model, not the account

**Choice:** Classify 429 and 402 as `ModelQuotaExhausted` until `Retry-After` or the configured cooldown. Poll `/v1/usage` for display only.

**Rationale:** A spent allowance still serves the free models, and Extra Usage can serve paid ones from the balance; cooling the account, or acting on the usage windows, would refuse requests the gateway accepts. The live smoke exposed a pool bug on this path: a sticky hit ignored model cooldowns, so a session bound to the refused account retried the same refusal. The patch makes a sticky hit require that the bound account is not cooling for the model, which also corrects Claude's model-scoped windows, and adds failing-before regression coverage.

### Always send a session

**Choice:** Send the request's sticky key as `x-opencode-session`, or, without one, `underclass-<digest>` of the conversation's opening.

**Rationale:** The gateway rejects session-less requests outright. The digest stays stable across the turns of one conversation, and only feeds the header, so keyless requests still create no Underclass binding.

### Store keys so an older build is inert

**Choice:** Validate a key against `/v1/usage` before storing it, and store it as an access token that expired at the epoch, with no refresh token.

**Rationale:** Builds without the backend parse unknown backends as Codex. If the key were stored as a refresh token, like Copilot's token, an older build would rotate it against `auth.openai.com` and so disclose it to OpenAI. As an expired access token without a refresh token, an older build has nothing to refresh or send and marks the account `auth_error` when it selects it.

### Extend the managed OMP provider

**Choice:** Add `underclass-opencode-go` entries to the existing `underclass` provider as `underclass/opencode-go/<id>`. Use `openai-responses` for models OMP's bundled catalog serves through Responses and `openai-completions` otherwise, reuse the bundled compatibility flags when the API matches, and set `supportsPromptCacheKey`. Import the bundled catalog from `@oh-my-pi/pi-ai`.

**Rationale:** The existing `underclass/**` picker pattern covers the new models. The gateway behind Underclass is the one OMP's native `opencode-go` provider calls, so its request shaping applies unchanged. Chat Completions sends the session key only with `supportsPromptCacheKey`. britton-desktop's user profile still runs OMP 18.3.0, which lacks `@oh-my-pi/pi-catalog/models`; `@oh-my-pi/pi-ai` loads in 18.3.0, 18.12.5 and 18.12.6.

### Activate britton-desktop through a runtime drop-in

**Choice:** Run the patched package through `/run/systemd/system/underclass.service.d/50-opencode-go.conf`, which replaces only `ExecStart`, with GC roots under `~brittonr/.local/state/underclass-opencode-go/`. Link the evaluated extension into each OMP user's extension directory, on aspen3 too.

**Rationale:** A Clan deployment of britton-desktop from the working tree is not available: its uncommitted lock update moves the machine to nixpkgs `58deea6`, and the toplevel fails to build in `tt-metal-fetch-queue-diagnostics` (`tt_metal/sources.cmake.rej`). The evaluated unit differs from the running one only in `ExecStart` and nixpkgs-derived environment, so replacing `ExecStart` alone changes nothing else. A reboot drops the override; the generation's binary then marks the OpenCode Go accounts `auth_error` without sending their keys.

### Forward OpenCode Go chats through the mesh gateway

**Choice:** Extend onixpkgs' `underclass-mesh-gateway` to advertise catalog entries owned by `underclass-opencode-go` next to the Codex ones, and forward chat completions for `opencode-go/` models to Underclass's `/v1/chat/completions` as they are, dropping only Mesh-LLM's chat-template switches. Answers, errors and `Retry-After` come back unchanged, and a streamed answer is relayed one whole SSE event per HTTP chunk. A conversation without a key of its own, in the body or the `session-id` header, gets the same derived affinity key as on the Codex path. Activate it on britton-desktop through `/run/systemd/system/underclass-mesh-gateway.service.d/50-opencode-go.conf`, built from the gateway commit with `--override-input onixpkgs`.

**Rationale:** Underclass's OpenCode Go backend already speaks chat completions, so translating to Responses, as the Codex path must, would only lose fields such as output caps and reasoning effort. Mesh-LLM 0.72.2 reads an extra endpoint's body without decoding its chunked framing: with the previous byte-for-byte relay, a chunk boundary inside an event broke Mesh's `/v1/responses` translation and aborted the client's stream, and writing each event as its own chunk fixed it. The derived key keeps a keyless mesh conversation on one account, which OpenCode Go's prompt cache needs. The britton-desktop deployment blocker above applies here too, and building the unit with only `onixpkgs` overridden leaves every other input as deployed.

### Deploy the britton-desktop working tree as generation 876

**Choice:** At the operator's direction, deploy the whole working tree, including its uncommitted nixpkgs `58deea6` update and other pending host changes, after repairing what that update broke: rebase the desktop's fetch-queue diagnostics patch onto tt-metal 0.78.0, give the standalone tt-umd 0.9.12 a Python-first include in its new simulation bindings and `-Wno-error=deprecated-declarations` for GoogleTest 1.18, and drop the pyopenjtalk test patch and RWKV's metal-077 patch, which upstream now carries. Activate with `nix-env --set` and `switch-to-configuration switch` under `systemd-run`, then remove both runtime drop-ins. Leave Home Manager's failing activation alone.

**Rationale:** The running generation 875 came from an uncommitted working tree that no longer exists, so no committed lineage reproduces it, and HEAD alone would have reverted the tt-metal, calibre and module-certificate repairs it runs. Each repair keeps its cause in a comment beside it.

### Restart stale OMP sessions through herdr, and deploy aspen3

**Choice:** At the operator's direction, watch every OMP session that started before its machine's provider changed, and restart each once herdr reports it idle in an unfocused pane. A restart sends SIGTERM, presses Enter at the fresh shell prompt, and resumes the same session file with `herdr agent start … -- --resume=<file>`. Sessions that are working or blocked on a question are left until they go idle, and the operator restarts the session they are talking in. Deploy aspen3 from the same working tree so its Home Manager owns the provider link.

**Rationale:** OMP loads an extension once per process and has no reload, so the new provider and its OpenCode Go models reach an open session only through a restart. SIGTERM runs OMP's own cleanup without typing into an editor that may hold an unsent draft, and resuming the session file keeps the conversation. aspen3's earlier hand-made link would have stopped its next Home Manager activation; its new generation links the same provider build.

### Track the brittonr/underclass fork

**Choice:** Rebase the commit onto upstream `main` (`d7a0ccf2`, manual token refresh, ADR 0026) and publish it as `main` of the public fork `github:brittonr/underclass` (`773c236d`). The `underclass` input tracks the fork; `pkgs/underclass`, its patch and the module and `tools.nix` overrides are gone, so the pool runs the input's own package. Upstream's refresh endpoint treats every backend but Copilot as refreshable, which would have returned a revoked OpenCode Go key to rotation, so the rebased commit makes `refreshes_with_issuer` false for `opencode-go` (409 `not_refreshable`) and adds a regression test. onix-core `main` (`9914d811`) carries only the input move; britton-desktop runs it from the working tree as generation 877.

**Rationale:** The patch no longer applied to upstream `main`. A fork keeps the commit rebased and tested where it lives, and onix-core `main` builds it without a vendored patch. The move changed only the Underclass package (`nix store diff-closures`: `underclass: 39.7 KiB`), and aspen3's closure holds no Underclass package.

## Risks / Trade-offs

- The patched build also brings the two upstream commits between the running `39f5766` and the locked `c58a9728`: the free-plan gate and the Claude expired-token fix.
- Rolling back to generation 875 also reverts every other change generation 876 brought, including the nixpkgs update and Qwen3.8's enablement. Rolling aspen3 back to generation 101 reverts its nixpkgs update as well.
- A spent allowance costs one refused attempt per paid model per account before the cooldown is known, and restarts relearn the cooldowns.
- Every mesh peer that names an `opencode-go/` model spends the desktop's OpenCode Go allowances. While they are spent, paid models answer 429 with `Retry-After` and `beam-free` keeps answering.
- britton-desktop's OMP provider link stays manual, which `onix.underclass.mesh.deployment` forbids, because its Home Manager activation fails on a foreign `~/.config/systemd/user/meshtop.service` link. aspen3's link is managed since generation 102.
- A watcher restart kills whatever is unsent in that session's editor. Restarts happen only in idle, unfocused panes.
- The `underclass-mesh` delta modifies requirements that `expose-underclass-mesh-llm` adds, so that change must be archived first.

## Rollback

Switch back to generation 875 (`/nix/var/nix/profiles/system-875-link/bin/switch-to-configuration switch` as root, after `nix-env -p /nix/var/nix/profiles/system --rollback`), and point `~/.omp/agent/extensions/underclass` back at the path in `~/.local/state/underclass-opencode-go/previous-omp-extension`. On aspen3, roll back to generation 101 the same way; its Home Manager then links the previous provider again. Generation 875's Underclass then reads the OpenCode Go accounts as Codex and its gateway advertises only Codex models, so delete the OpenCode Go accounts first, or re-enable them when a patched build runs again. Stop the session watchers with `systemctl --user stop omp-provider-restart.service` on each machine.

To undo only the fork move, switch britton-desktop back to generation 876 (`system-876-link`), which runs the patched upstream build; the fork adds no schema change, so the pool needs no account changes.
