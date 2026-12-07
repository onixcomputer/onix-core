## Why

Run MLX on the Mac Pro's Apple GPU while it remains on its current NixOS generation. Upstream MLX uses Metal for Apple GPUs and does not provide a Vulkan backend.

## What Changes

Wrap the hash-pinned `omarchy-mlx` Vulkan release in `onixpkgs` for NixOS AArch64. Install it in an independent Nix profile once the checked GPU computation succeeds on the Mac.

## Impact

Do not switch the system, activate deferred Wi-Fi, replace Mesa or the kernel, install ANE components, start a service, or download model weights.
