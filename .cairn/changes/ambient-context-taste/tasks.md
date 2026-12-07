## Phase 1: Implementation

- [x] [parallel] Implement `onix-ctx` with bounded window, redacted clipboard, git and mneme probes on Linux and macOS. r[onix.ambient-context.collect] r[onix.ambient-context.redaction]
- [x] [parallel] Implement `onix-ask` routing to local models, Herdr, OMP and stdout. r[onix.ambient-context.ask]
- [x] [parallel] Implement `onix-taste` record, summary, distill, card and recall over the shared journal contract. r[onix.taste.journal] r[onix.taste.distill] r[onix.taste.recall]
- [x] [serial] Author the `taste-distill` Lattice workflow with a native condition gate for decision cards. r[onix.taste.workflow]
- [x] [serial] Package the tools for every brittonr profile, install the workflow, and add the Linux daily timer. r[onix.ambient-context.packaging] r[onix.taste.distill]

## Phase 2: Verification

- [x] [serial] Byte-compile all scripts and smoke-test every tool in a temporary state directory against a synthetic mneme workspace. r[onix.ambient-context.collect] r[onix.taste.journal] r[onix.taste.distill] r[onix.taste.recall]
- [x] [serial] Check the workflow with `lattice import --check`, evaluate aspen3 and britton-air, and build the packages locally. r[onix.taste.workflow] r[onix.ambient-context.packaging]
