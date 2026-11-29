## ADDED Requirements

### Requirement: Credit-aware Codex admission

r[onix.underclass.codex.credit_admission] The desktop Underclass service MUST admit included or credit-backed Codex usage. It MUST honor credit and spend blocks without blocking an available included allowance. It MUST preserve disabled and authentication-error states.

#### Scenario: Credit access after included quota exhaustion

- GIVEN an exhausted included allowance and usable credits without a credit or spend block.
- WHEN a client requests a Codex model.
- THEN the account MUST remain eligible.
- AND the proxy MUST NOT redeem a banked reset.

#### Scenario: Explicit credit block

- GIVEN an exhausted included allowance and an explicit credit or spend block.
- WHEN the proxy polls usage.
- THEN credit metadata MUST NOT readmit the account.

### Requirement: Scoped persistent deployment

r[onix.underclass.codex.scoped_deployment] The deployment MUST use a published, tested fork revision. It MUST preserve existing credentials, state, service settings, and unrelated system configuration.

#### Scenario: Desktop deployment

- GIVEN the tested source pin and generated Underclass unit.
- WHEN the unit replaces the active desktop service.
- THEN real pooled Sol inference MUST succeed through the cproof account.
- AND the banked reset count MUST remain unchanged.
- AND the persistent attachment and GC root MUST retain the selected unit.
