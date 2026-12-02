## Mac Pro review login

- [x] [serial] Land the pinned package and define the restricted Mac-only operator login. r[onix.britton-mac-pro.review-login]
- [x] [serial] Build and qualify the candidate without changing kernel or management settings. r[onix.britton-mac-pro.review-login]
  - The native candidate has the same kernel and initrd as the active system. OpenSSH parsed the candidate config; removing the one review Match block gives the unchanged root config. Root and review use the same already enrolled restricted key. Native Cairn validation and proposal, design and tasks gates passed.
- [x] [serial] Deploy from onix-core main via the Clan backend and verify accepted and refused SSH actions. r[onix.britton-mac-pro.review-login]
  - `onix-deploy` switched to generation 7 from `6e68ecc29e`. No failed units. The pinned reviewer ran as the dedicated account; authenticated shell, arbitrary command, PTY, and forwarding probes were denied. Root SSH, the running kernel and initrd, USB route, Tailscale, boot ID, and recovery files matched the baseline.
- [x] [serial] Run repository questions with metrics only and confirm root management still works. r[onix.britton-mac-pro.review-login]
  - One review of the tracked DGX runbook: one miss and two hits. Retained cache status and timings only; no request or answer content.

  | Cache | First token (ms) | Complete response (ms) |
  | --- | ---: | ---: |
  | Miss | 17921 | 20057 |
  | Hit | 1597 | 3747 |
  | Hit | 1474 | 3621 |
