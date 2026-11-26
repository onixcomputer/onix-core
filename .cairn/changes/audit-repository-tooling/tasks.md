## Phase 1: Audit and reproduce

- [x] [serial] Inspect repository structure and existing work, validate the baseline Cairn layout, and reproduce root pytest collection failure. r[onix.audit.root_tests]
- [x] [serial] Complete independent flake, script, and service audits and record confirmed findings and limitations. r[onix.audit.evidence]
- [x] [serial] Reproduce HTTP-error acceptance in the existing prefetch helper using loopback-only inputs. r[onix.audit.prefetch]

## Phase 2: Implement and verify

- [x] [serial] Bound root pytest discovery and remove non-behavioral file-existence smoke tests. r[onix.audit.root_tests]
- [x] [serial] Reject HTTP download errors in the prefetch helper and exercise successful, redirected, and failed requests. r[onix.audit.prefetch]
- [x] [serial] Replace upmpdcli's plaintext password setting with a runtime credential file, reproduce synthetic store exposure before the fix, and exercise private runtime rendering and rejection paths afterwards. r[onix.audit.mpd_credentials]
- [x] [serial] Correct existing Cairn documentation and document root/package test boundaries. r[onix.audit.documentation]
- [x] [serial] Run focused validation and native Cairn validation plus proposal/design/tasks gates, and record the observed results and remaining risks. r[onix.audit.evidence]
