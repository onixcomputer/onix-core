## Native MLX

- [x] [serial] Build the hash-pinned `onixpkgs` wheel wrapper for AArch64 Linux. r[onix.britton-mac-pro.mlx-vulkan]
  - Built `omarchy-mlx` 0.7.41 from the SHA-256-verified CPython 3.14 release wheel using the deployed nixpkgs cohort. `autoPatchelf` resolved all required ELF libraries.
- [x] [serial] Prove real M2 Ultra Vulkan computation and retain the verified runtime in a separate Nix profile. r[onix.britton-mac-pro.mlx-vulkan]
  - An unprivileged native smoke selected `Device(gpu, 0)` on Apple M2 Ultra (G14D B1) using Honeykrisp / Mesa 26.2.6. Explicit GPU FP32 matrix multiplication and softmax matched independent CPU references. The runtime reported a 62 GiB heap; no model or performance claim was tested.
  - Installed the verified derivation at `/nix/var/nix/profiles/omarchy-mlx`. Use `bin/mlx-omarchy-info` to inspect the device or `bin/mlx-omarchy` as the Python interpreter.
- [x] [serial] Verify the system generation and USB Ethernet route are unchanged. r[onix.britton-mac-pro.mlx-vulkan]
  - The boot ID, `system-5-link`, wired ifindex and carrier, USB default route, and pinned Tailscale SSH were unchanged. No system switch, daemon, model download, or Wi-Fi activation.

- [x] [serial] Qualify and install the opt-in M2 Ultra decode launcher. r[onix.britton-mac-pro.mlx-vulkan]
  - Inference Lab `runs/mlx-m2-ultra/qmm-abba-g14d` recorded 24/24 matched Qwen3-4B 4-bit runs. The 2×16 Q4 group-64 geometry raised median decode from 38.14 to 49.31 tok/s at 512 prompt tokens and from 21.41 to 24.02 tok/s at 4096, without a first-token regression beyond local noise. Compiler Lab checked the Vulkan route and independent FP64 references; the Q4 variants were bit-identical on all native fixtures.
  - Left split-K and prefill defaults unchanged. Both measured split-K combinations missed the 4096-token first-token gate despite faster decode.
  - Built the same verified launcher natively, replayed both output-ID sequences through it, and installed it at `/nix/var/nix/profiles/omarchy-mlx-m2-ultra/bin/mlx-omarchy-m2-ultra`. The stock MLX profile, driver, generation 5, boot ID, USB Ethernet and Tailscale stayed unchanged. No matching GPU reset or timeout appeared in the measured journal interval.

- [x] [serial] Compare the newer Vulkan runtime against the tuned rollback and retain the winner separately. r[onix.britton-mac-pro.mlx-vulkan]
  - Generation 6: both v0.7.55 arms matched all 64 generated IDs at both shapes in the six counterbalanced runs and executed physical Vulkan dispatches. Default v0.7.55 raised median decode from 49.10 to 67.12 tok/s at 512 prompt tokens and from 24.00 to 60.31 at 4096, with lower first-token latency at both lengths. Forcing `2x16` on the new wheel brought no repeatable gain.
  - Installed `/nix/var/nix/profiles/mlx-fast/bin/mlx-omarchy`; the installed launcher replayed both token streams exactly. The earlier profiles, Mesa build, current system, boot ID and USB/Tailscale path stayed unchanged.
  - On the same 76-core GPU, a scratch `HK_SYSMEM` override advertised 96 GiB and proved readback from 56 GiB of live arrays, but the next pressure step ran out of GPU buffer virtual-address space while host RAM remained available. The override was not installed.
