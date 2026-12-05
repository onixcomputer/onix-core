## REMOVED Requirements

### Requirement: Banked SHA-256 batch

r[onix.britton-mac-pro.sha-bank] **Reason:** live requalification showed no difference from the unpinned four-worker batch. **Migration:** drop the `--bank` option; `mac-pro-sha256sum [--] FILE...` remains the supported form.
