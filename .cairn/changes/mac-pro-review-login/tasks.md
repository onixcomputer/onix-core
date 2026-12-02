## Mac Pro review login

- [x] [serial] Land the pinned package and define the restricted Mac-only operator login. r[onix.britton-mac-pro.review-login]
- [x] [serial] Build and qualify the candidate without changing kernel or management settings. r[onix.britton-mac-pro.review-login]
  - The native candidate has the same kernel and initrd as the active system. OpenSSH parsed the candidate config; removing the one review Match block gives the unchanged root config. Root and review use the same already enrolled restricted key. Native Cairn validation and proposal, design and tasks gates passed.
- [ ] [serial] Deploy from onix-core main via the Clan backend and verify accepted and refused SSH actions. r[onix.britton-mac-pro.review-login]
- [ ] [serial] Run repository questions with metrics only and confirm root management still works. r[onix.britton-mac-pro.review-login]
