## Phase 1: Refresh locks

- [x] [serial] Refresh moving root flake inputs while retaining reviewed compatibility pins and unrelated pending changes. r[onix.dependencies.refresh]
- [x] [serial] Refresh the standalone development lock against the updated root input graph. r[onix.dependencies.coherence]
- [x] [serial] Publish the approved supported Penpot package through onixpkgs and synchronize both consumer locks to that exact revision. r[onix.dependencies.compatibility] r[onix.dependencies.coherence]

## Phase 2: Verify consumers

- [x] [serial] Evaluate affected fleet configurations and the development environment; repair observed update-induced consumer incompatibilities. r[onix.dependencies.compatibility] r[onix.dependencies.verification]
- [x] [serial] Run a real local tool smoke scenario from the refreshed environment and record exact verification results and changed input identities without deploying machines. r[onix.dependencies.verification]
- [x] [serial] Run the native Cairn change gates and repository validation, recording unrelated existing findings without changing their scope. r[onix.dependencies.verification]
