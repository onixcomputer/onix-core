## Phase 1: Establish exact prerequisites

- [x] [serial] Identify a compatible source-pinned XRT/XDNA userspace stack without replacing the existing kernel or firmware. r[onix.aspen3.npu.runtime]
- [x] [serial] Correlate SSD transport faults, power/topology state and active filesystem users before choosing a repair. r[onix.aspen3.usbssd.repair]

## Phase 2: Implement and exercise the NPU

- [x] [serial] Build the reusable runtime package and integrate reviewed canonical packaging without publishing unrelated work. r[onix.aspen3.npu.runtime]
- [x] [serial] Run a normal-user NPU query and bounded real hardware operation; record actual result and power-mode behavior. r[onix.aspen3.npu.execution]

## Phase 3: Repair and verify storage

- [x] [serial] Obtain exact approval for any disruptive storage action and perform the evidence-backed repair without altering user data or mount identity. r[onix.aspen3.usbssd.repair]
- [x] [serial] Verify isolated filesystem integrity I/O and new transport evidence after the repair, retaining any unresolved hardware prerequisite. r[onix.aspen3.usbssd.integrity]

## Phase 4: Integrate evidence

- [x] [serial] Verify affected full-flake configuration, update the feature matrix, run native Cairn gates/validation and retain sanitized evidence. r[onix.aspen3.npu.execution] r[onix.aspen3.usbssd.integrity]

## Phase 5: Admit the managed runtime

- [x] [serial] Obtain point-of-risk approval for the actual managed-generation activation plan, apply the approved per-account256MiB policy and SDK, and verify fresh normal-user access without a command-local resource override. r[onix.aspen3.npu.runtime] r[onix.aspen3.npu.execution]

## Phase 6: Contain the recurrent storage failure

- [x] [serial] Correlate the new transport errors, journal abort and storage-service failures; retain the earlier bounded integrity result without claiming lasting reliability. r[onix.aspen3.usbssd.repair] r[onix.aspen3.usbssd.integrity]
- [x] [serial] Obtain exact approval for containment, stop storage clients before RustFS, stop the mount/automount, and verify the original filesystem is unmounted without forcing, checking or repairing it. r[onix.aspen3.usbssd.repair]
- [x] [serial] Run the separately approved offline read-only filesystem check without journal replay, record its actual exit status and limitations, and verify storage remains offline. r[onix.aspen3.usbssd.repair] r[onix.aspen3.usbssd.integrity]
- [x] [serial] Inspect configured backup scope and reachable destination capacity without initializing an archive, creating an image or altering source metadata. r[onix.aspen3.usbssd.repair]
- [ ] [serial] Obtain an adequate recovery destination or existing SSD backup and verify the pre-recovery backup before metadata-writing recovery, as explicitly requested. r[onix.aspen3.usbssd.repair]
- [ ] [serial] Establish stable connectivity and obtain fresh explicit approval before journal replay or filesystem repair. r[onix.aspen3.usbssd.repair]
- [ ] [serial] Complete the approved filesystem recovery, repeat isolated bounded integrity I/O with new transport observations, and restore services only after acceptable results. r[onix.aspen3.usbssd.integrity]

