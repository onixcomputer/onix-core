## Phase 1: Implementation

- [ ] [serial] Create declarative `molten-agent-guest` Cloud Hypervisor NixOS profile with embedded `rex.service`, Tailscale identity, shared `kache`/`sccache`/`niks3` cache config, and pinned cross-host CPU compatibility flags. r[cairn.developer_experience.agent_microvm_rex_mobility.core]
- [ ] [serial] Wire `rex-niri pour --guest-move <guest> <target-host>` to call Kiln's guest-move plan/submit/status APIs. r[cairn.developer_experience.agent_microvm_rex_mobility.cli]
- [ ] [serial] Add flake evaluation checks validating guest image build, pinned CPU compatibility profile, and embedded Rex trust/switch-safety config. r[cairn.developer_experience.agent_microvm_rex_mobility.verification]
- [ ] [serial] Run two-host KVM pause/checkpoint/restore qualification (`britton-desktop` ↔ `aspen3`) verifying live Rex client reconnect and retained build/agent state. r[cairn.developer_experience.agent_microvm_rex_mobility.verification]
