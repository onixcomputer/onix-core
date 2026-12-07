# Apple GPU (`dougallj/applegpu`) Reference for `britton-mac-pro`

Reference notes for using [dougallj/applegpu](https://github.com/dougallj/applegpu) alongside `britton-mac-pro`.

## Hardware & Driver Baseline (`britton-mac-pro`)

- **Machine**: Apple Mac Pro (M2 Ultra, 2023 — `apple,j180d` / `apple,t6022`)
- **GPU**: Apple G14D B1, 63,488 MiB unified device-local heap, 32 KiB shared memory
- **OS / Driver**: NixOS Linux (Asahi kernel 7.3.7) + Mesa 26.2.6 Honeykrisp Vulkan 1.4 (`asahi_icd.aarch64.json`) + RustiCL OpenCL (`RUSTICL_ENABLE=asahi`)
- **Active GPU workloads**: `omarchy-mlx` (`mac-pro-mlx-serve`, Qwen3-4B-4bit via Honeykrisp Vulkan) and FFmpeg Vulkan/OpenCL filters (`machines/britton-mac-pro/{configuration.nix,mlx-serve.nix,mlx-serve.py}`)

## Compatibility with `dougallj/applegpu`

- **Runs directly on Linux (`britton-mac-pro`)**:
  - `disassemble.py` — standalone Python 3 raw AGX shader disassembler
  - `assemble.py` — standalone Python 3 AGX assembler for tiny test kernels
  - `applegpu.py` & `fma.py` — ISA tables, instruction encodings, and Python instruction-level emulator (`CoreState`), including `fmadd32`-to-FP16 double-rounding semantics
  - `docs.html` ([online](https://dougallj.github.io/applegpu/docs.html)) — G13 ISA reference
- **Requires macOS (use `cproof-brittonr` or `britton-air`)**:
  - `compiler_explorer.py` (`xcrun metal` + `xcrun metal-tt` + Mach-O shader extraction)
  - `metallib_replacer.py` and `hwtestbed`
- **G13 vs. G14D caveat**:
  - `dougallj/applegpu` targets G13 (M1). G14D (M2 Ultra) shares almost the entire base ISA, though newer G14-specific extensions are not all covered.
  - On `britton-mac-pro` itself, Mesa 26.2.6 Honeykrisp already embeds the upstream G14-aware AGX compiler and disassembler (`AGX_MESA_DEBUG=shaders` / `ASAHI_MESA_DEBUG=shaders`).

## Intended Uses

1. **Apple Metal vs. Honeykrisp shader codegen diffing**:
   - Compile hot MLX or FFmpeg kernels with `compiler_explorer.py` on macOS (`cproof-brittonr` / `britton-air`, e.g. `xcrun metal-tt -arch applegpu_g14g` or `applegpu_g13g`) to inspect Apple's Metal AGX output.
   - Dump Honeykrisp's generated AGX assembly on `britton-mac-pro` via `AGX_MESA_DEBUG=shaders` and compare register pressure/spills, `wait` scoreboard stalls, `device_load` vectorization, and `ffma`/`simd_shuffle` lowering.
2. **Numerical / rounding parity checks**:
   - Use `fma.py` and `applegpu.CoreState` to diagnose subtle FP16/FMA rounding differences between Metal MLX and Honeykrisp MLX.
3. **Standalone AGX reference for low-level GPU work**:
   - Use `docs.html`, `applegpu.py`, and `assemble.py` as a compact ISA reference/assembler for raw `/dev/dri/renderD128` compute experiments or non-Mesa / Redox OS GPU bring-up on `britton-mac-pro`.
