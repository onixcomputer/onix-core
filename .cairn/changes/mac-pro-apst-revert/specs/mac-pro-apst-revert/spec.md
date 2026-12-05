## REMOVED Requirements

### Requirement: The internal NVMe does not enter deep APST states

r[onix.britton-mac-pro.apst-off] The Mac Pro MUST no longer carry `nvme_core.default_ps_max_latency_us=0`; live requalification after the approved reboot showed the idle-then-read latency unchanged, so the parameter is inert. **Migration:** boot the new generation; the command line returns to `... nvme_apple.flush_interval=0 root=fstab ...`.
