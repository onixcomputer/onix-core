# Tasks

## 1. Evaluate and build the bump

- [x] [serial] Pin d01179ea, drop the upstream AQC113 patch, and build on the Mac Pro. r[onix.britton-mac-pro.asahi-pin]

## 2. Deploy and qualify

- [x] [serial] Deploy generation 179 through Clan, reboot, and verify boot plus suite spot checks. r[onix.britton-mac-pro.asahi-pin]
  - Built linux-asahi 7.3.7, u-boot, initrd, and the system closure on the Mac Pro (system `gcflmq29…`).
  - Generation 179 activated through `onix-deploy` under the strict Clan shim; reboot returned on `7.3.7` with zero failed units and the known boot-time error set (cma, macsmc sensors, of_irq_parse_pci, switchtec, dcp, brcmfmac, avd).
  - Storage health, Tailscale, and the RTL8156 uplink verified. Asahi VP9 VA-API hardware decode verified end to end (`asahi-va-driver` via `/dev/video0`); the earlier media fixtures are no longer staged, so the H.264/AV1 suite cases were not replayed (both generations use Mesa 26.2.6, whose asahi driver exposes VP9 profiles).
  - Re-reconciled onto main after the PDF/AVIF manifest-sort line moved unrelated Mac configuration; generation 181 deployed the final main commit `745a3d73` and is live.
