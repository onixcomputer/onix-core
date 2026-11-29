## ADDED Requirements

### Requirement: OpenCode Go pool backend

r[onix.underclass.opencode_go.backend] Every machine that runs the Underclass pool MUST run an Underclass build with an `opencode-go` backend. The backend MUST pool OpenCode Go Console API keys, catalog their models as `opencode-go/<upstream id>`, and send each request to the gateway's OpenAI API under the upstream id with the pooled key, Underclass's own user agent and the request's sticky key as `x-opencode-session`. A 429 or 402 from the gateway MUST cool only the refused model on that account, until the gateway's Retry-After when it sends one. Codex, Copilot and Claude Code routing and the ownership of their catalog entries MUST NOT change.

#### Scenario: Namespaced routing

- GIVEN an enrolled OpenCode Go key and the Codex catalog entry `gpt-6-luna`
- WHEN a client requests `opencode-go/kimi-k3` and then `gpt-6-luna`
- THEN the first request MUST reach `https://opencode.ai/inference/go/openai/v1/...` as `kimi-k3` with the pooled key and session header
- AND the second MUST still be served by a Codex account
- AND `/v1/models` MUST keep `gpt-6-luna` owned by `underclass-codex`

#### Scenario: Spent allowance

- GIVEN a key whose OpenCode Go allowance is spent
- WHEN a paid model is requested
- THEN the refused model MUST cool on that account and the request MUST fail over to another healthy account
- AND the same account MUST keep serving the free models

### Requirement: Runtime key enrollment

r[onix.underclass.opencode_go.enrollment] OpenCode Go keys MUST be enrolled at runtime through the authenticated loopback admin API, which MUST validate each key against the gateway's usage API before storing it in the pool database. A key MUST NOT appear in the repository, the Nix store, a label, a log or an API response, and a key the gateway rejects MUST NOT be stored.

#### Scenario: Expired key

- GIVEN a Console key the gateway reports as expired
- WHEN it is submitted for enrollment
- THEN the admin API MUST answer with the gateway's rejection and MUST NOT create an account

### Requirement: OMP OpenCode Go models

r[onix.underclass.opencode_go.omp] The managed OMP `underclass` provider MUST advertise every catalog entry owned by `underclass-opencode-go` as `underclass/opencode-go/<upstream id>`, with the server's name and token limits. It MUST use OpenAI Responses for models OMP's bundled OpenCode Go catalog serves through Responses and Chat Completions otherwise, reuse the bundled request compatibility when the API matches, and send the session prompt-cache key. The Codex entries MUST stay unchanged, and Claude and Copilot entries MUST NOT be advertised.

#### Scenario: Picker lists pooled OpenCode Go models

- GIVEN the desktop pool catalogs OpenCode Go models
- WHEN OMP refreshes the `underclass` provider
- THEN `underclass/opencode-go/<id>` models MUST be selectable next to the Codex models
- AND a request for one MUST reach Underclass carrying the prompt-cache key

### Requirement: Observed verification

r[onix.underclass.opencode_go.verification] Verification MUST include the upstream test suite on the patched source, the package build, machine evaluation, the real gateway contract with the user's keys, activation on britton-desktop, and OMP discovery and inference through the pool. It MUST record spent allowances and other quota limits as observed, and MUST NOT claim paid-model inference while every enrolled allowance is spent.
