## Runtime

The [upstream MLX install guide](https://ml-explore.github.io/mlx/build/html/install.html) documents macOS Metal, Linux CPU, and NVIDIA CUDA. Use the community [omarchy-mlx v0.7.41 release](https://github.com/joshuaswarren/omarchy-mlx/releases/tag/v0.7.41) for Apple GPU compute on Linux. Pin the AArch64 Python 3.14 wheel by its published SHA-256. Its `libmlx.so` and bundled OpenBLAS require glibc 2.43; the live NixOS host has glibc 2.44 and 16 KiB pages. Patch executable/library paths in the Nix build and omit the unused ANE worker and model bundles.

Select the existing Honeykrisp ICD per invocation. Mesa 26.2.6 is newer than the project's documented floor for the stock ICD; that fact does not itself qualify the M2 Ultra or guarantee model performance. No private driver replaces the system Mesa. No CPU or software Vulkan result counts as success.

## Validation

Run the runtime with an unprivileged transient systemd service, a read-only host filesystem, no network, and the existing render node. Check the selected GPU and execute FP32 matrix multiplication and a nonlinear MLX computation against independent results. Install only the verified derivation into a dedicated profile; preserve the live generation, boot ID and wired management path. The launchers do not start a daemon.

## M2 Ultra decode tuning

Keep the stock `omarchy-mlx` profile as the default and rollback. The opt-in `omarchy-mlx.m2Ultra` interpreter reuses the exact same wheel and ICD and selects only the qualified 2×16 Q4 group-64 decode geometry. The split-K combinations matched output IDs but failed the long-prompt TTFT gate, so prefill, split-K and RMSNorm remain at their stock settings.

Inference Lab checks warmed Qwen3-4B 4-bit prefill and fixed-length greedy decode in counterbalanced blocks at 512 and 4096 prompt tokens. Compiler Lab checks the changed kernels against independent binary64 references and observes the actual Vulkan dispatch IDs. Install the opt-in launcher only if both gates pass, then check its generated IDs against the stock run. Do not infer another model's correctness or performance from these workloads, or enable split-K globally.

## Fast runtime

`mlx-fast` uses the verified v0.7.55 CPython 3.14 AArch64 wheel (release commit `d75a3d0a`) on the same Honeykrisp ICD, without forcing the older Q4 geometry. Keep the earlier profiles for rollback. The retention gate is exact token parity and physical GPU dispatch with lower decode time on the two frozen shapes. A larger advertised `HK_SYSMEM` value is not proof of usable capacity; leave it unset because Mesa exhausted its GPU address window in the allocation trial.
