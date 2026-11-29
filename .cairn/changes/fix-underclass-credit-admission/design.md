## Context

The live usage response reports an exhausted included allowance, usable credits, and no credit or spend block. The pool marks this account `cooling`.

## Decision

Use one eligibility rule for quota polls, automatic reset selection, manual reset refusal, and readmission. Included usage remains valid despite credit limits. Credit-backed access needs credit or unlimited access with no explicit overage or spend block. Missing credit metadata grants no credit access.

## Deployment

Publish tested revision `af8ca95df1a43ebf87ac61c674cf75fa863de697` and update only the `underclass` lock node. Build the generated desktop unit. Accept only the intended executable change.

Use the persistent unit attachment convention in `docs/meshtop.md`. Attach the unit under `/etc/systemd/system.control` and retain its closure through a GC root. The existing `PartOf` relationship restarts the mesh gateway with Underclass. Preserve the current system generation and all existing credentials.

## Verification

The regression fails before the correction. All 223 source tests pass after the correction. An isolated server smoke returns HTTP 200 and complete SSE output without reset consumption.

Production verification must confirm the selected executable, cproof admission, real Sol output, and unchanged banked resets. Record results in `verification.json`.

## Return to Generation Control

After a later full system switch, remove the attachment only when the generation selects the corrected package. Then remove its extra GC root.
