## Mac Pro OpenCL Gaussian offload

- [x] [serial] Verify the physical Rusticl renderer and select a filter that meets the CPU, throughput and quality gates. r[onix.britton-mac-pro.opencl-gaussian]
  - The active Mesa derivation's OpenCL output identified the Apple M2 Ultra (G14D B1) in a confined unprivileged proof. Non-local means missed the texture fidelity gate and unsharp was slower in isolation; neither is installed.
  - Four 96-frame Gaussian pairs gave CPU → GPU process times of 3.167 → 1.283 s at 720p and 6.066 → 2.626 s at 1080p. GPU medians were 76.8 and 38.4 fps; minimum CPU-to-GPU PSNR was 51.156 and 63.337 dB. Select the path for CPU headroom, not minimum elapsed time.
- [x] [serial] Build the exact Mac-only launcher and preset, compare boot and graphics inputs, and repeat the bounded proof. r[onix.britton-mac-pro.opencl-gaussian]
  - The patched Mesa OpenCL output was present on the Mac but had no signed substitute for the controller; a local rebuild timed out. Select the cache-signed Rusticl output of the same locked Mesa release and repeat the full workload. The installed Vulkan graphics build is not replaced.
  - The `qyvdlzvl` closure adds only one command and one preset to the profile. The existing commands, other filters, display driver selection, render permissions, kernel, initrd, EFI hook, mounts, resource controls and management inputs match generation 59. Targeted `nixfmt` and local build passed.
  - The digest-matched launcher and preset used the physical Apple GPU with the signed ICD; empty invocation, argument forwarding and conflicting inherited ICD selection checks passed. Four measured pairs used 3.242 → 1.302 CPU seconds at 720p and 6.009 → 2.669 CPU seconds at 1080p. GPU medians were 75.5 and 38.4 fps, every run met the bound, and frame parity and the GPU/IOMMU fault check passed.
- [ ] [serial] Deploy through Clan from main and repeat the installed GPU, fidelity and recovery checks. r[onix.britton-mac-pro.opencl-gaussian]
