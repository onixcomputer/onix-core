## ADDED Requirements

### Requirement: Aspen3 selects the updated native OMP package

r[onix.omp.aspen3.update] Aspen3's normal user login MUST select the OMP package from the reviewed `llm-agents` pin. A stale user-profile package MUST NOT shadow that update. Scoped activation MUST preserve unrelated profile entries and MUST NOT switch unrelated host configuration.

#### Scenario: User login selects the update

- GIVEN the updated package has been activated in the existing user profile
- WHEN `brittonr` runs `omp --version` from a login shell
- THEN the reported version MUST match the reviewed package
- AND no additional command wrapper MUST be required

### Requirement: Underclass Codex discovery is authoritative

r[onix.underclass.catalog] The native OMP Underclass provider MUST discover all models owned by `underclass-codex` from the authenticated loopback catalog without a fixed ID allowlist or a bundled-catalog intersection. It MUST use server-advertised names and token limits as discovery inputs and bundled capability metadata when available; native OMP catalog and context-window policies MAY refine effective limits. Other backend surfaces MUST NOT be advertised as Codex Responses models. Discovery failures MUST NOT produce a fabricated catalog or silently switch providers.

#### Scenario: Catalog includes old and newly advertised Codex IDs

- GIVEN the server advertises a Codex model absent from the current OMP bundle and another Codex model present in it
- WHEN OMP discovers the Underclass provider
- THEN both models MUST be selectable without requiring bundled metadata for visibility
- AND a Claude or Copilot catalog entry MUST NOT become an Underclass Codex model

#### Scenario: Native request preserves the subscription wire contract

- GIVEN an authenticated discovered model
- WHEN native OMP sends a request
- THEN it MUST use the loopback `/v1/responses` surface and runtime proxy key
- AND it MUST retain the native session prompt-cache key
- AND it MUST omit unsupported output-token caps and developer-role emission

### Requirement: Every native Anthropic model is available

r[onix.omp.aspen3.anthropic] Aspen3's picker MUST allow all models in the installed OMP Anthropic catalog. The update MUST preserve native Anthropic authentication, saved model roles, unrelated picker entries and other configuration.

#### Scenario: A newly added Anthropic model is selectable

- GIVEN the updated OMP package includes an Anthropic model absent from the old picker list
- WHEN the model selector is opened
- THEN the model MUST pass the configured picker filter without an individual configuration edit

### Requirement: Activation has observed runtime evidence

r[onix.omp.aspen3.verification] Verification MUST observe the user-selected executable, complete provider model IDs, native picker settings and actual requests from Aspen3. Catalog visibility MUST NOT be reported as proof that every upstream account has access or quota. Credentials and upstream tokens MUST NOT appear in recorded evidence.

#### Scenario: Deployed provider verification

- GIVEN the updated package and provider are activated
- WHEN native catalog refresh, model selection and Underclass and Anthropic requests are exercised
- THEN evidence MUST record their observed outcomes and any quota or deployment limits
- AND unrelated host configuration and shared model services MUST remain unactivated
