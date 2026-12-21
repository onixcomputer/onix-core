#!/usr/bin/env python3
"""Loopback OpenAI-compatible HTTP server for pinned mlx-fast on M2 Ultra."""

import argparse
import atexit
import ctypes
import hashlib
import http.client
import importlib
import importlib.metadata
import json
import os
import queue
import signal
import socket
import subprocess
import sys
import threading
import time
import uuid
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

MLX_VERSION = "0.32.4.dev202612181808+53062f88"
LM_VERSION = "0.31.3"
TRACE_ABI_U64 = 11
CHUNK = int(os.environ.get("MLX_SERVE_KV_CHUNK", "64"))
PREFILL_STEP_SIZE = int(os.environ.get("MLX_SERVE_PREFILL_STEP_SIZE", "2048"))
MAX_BODY_BYTES = 2 * 1024 * 1024
MAX_KV_BYTES = int(os.environ.get("MLX_SERVE_MAX_KV_BYTES", str(16 * 1024**3)))
MAX_KV_ENTRIES = int(os.environ.get("MLX_SERVE_MAX_KV_ENTRIES", "16"))
MAX_DISK_KV_BYTES = int(os.environ.get("MLX_SERVE_MAX_DISK_KV_BYTES", str(32 * 1024**3)))
MAX_DISK_KV_ENTRIES = int(os.environ.get("MLX_SERVE_MAX_DISK_KV_ENTRIES", "32"))
MIN_DISK_KV_TOKENS = int(os.environ.get("MLX_SERVE_MIN_DISK_KV_TOKENS", "512"))
MAX_BATCH_REQUESTS = int(os.environ.get("MLX_SERVE_MAX_BATCH_REQUESTS", "256"))
ENABLE_FAST_PATHS = os.environ.get("MLX_SERVE_DISABLE_FAST_PATHS", "0") != "1"
ENABLE_FUSE_GATE_UP = os.environ.get("MLX_SERVE_FUSE_GATE_UP", "0") == "1"

_FAST_PATHS_STATE = {
    "installed": False,
    "zero_join_rope": False,
    "coopmat_qlinear_router": False,
    "zero_logprobs_batch": False,
    "fast_b1_step": ENABLE_FAST_PATHS,
    "fuse_gate_up": False,
}
_ROPE_FWD_STATE = {"epoch": 0, "key": None, "cos": None, "sin": None}
_ROPE_INV_CACHE = {}


def _reset_rope_fwd_epoch():
    _ROPE_FWD_STATE["epoch"] += 1
    _ROPE_FWD_STATE["key"] = None
    _ROPE_FWD_STATE["cos"] = None
    _ROPE_FWD_STATE["sin"] = None


def _qmm_routed_2d(mx, x, w, scales, biases, group_size, bits, mode):
    """Route batched quantized_matmul across Borealis QMV-batch8 and CoopMat Q4 cliffs.

    Measured live on Apple M2 Ultra (G14D B1, Borealis 27.0 + omarchy-mlx v0.7.58):
    - 3D (B, 1, K) triggers B serial M=1 GEMVs (re-reading weights B times).
    - 2D M <= 8 hits QMV_BATCH8_WIDE + QMV_Q4_B8_W2.
    - 2D M = 9..36 split into M <= 8 QMV-batch8 chunks avoids the non-CoopMat cliff (+1.96x-2.10x).
    - 2D M = 37..127 padded to M = 128 hits Borealis VK_KHR_cooperative_matrix Q4 GEMM.
    - 2D M >= 128 hits CoopMat Q4 GEMM directly (836 tok/s at B=128, 1,100+ tok/s at B=256).
    """
    if x.ndim == 2:
        m_rows, k_dim = x.shape
        out_shape = None
    elif x.ndim == 3 and x.shape[0] > 1:
        b_sz, t_len, k_dim = x.shape
        m_rows = b_sz * t_len
        out_shape = (b_sz, t_len)
        x = x.reshape(m_rows, k_dim)
    else:
        return mx.quantized_matmul(
            x,
            w,
            scales=scales,
            biases=biases,
            transpose=True,
            group_size=group_size,
            bits=bits,
            mode=mode,
        )

    if 9 <= m_rows <= 36:
        chunks = [
            mx.quantized_matmul(
                x[i : min(i + 8, m_rows)],
                w,
                scales=scales,
                biases=biases,
                transpose=True,
                group_size=group_size,
                bits=bits,
                mode=mode,
            )
            for i in range(0, m_rows, 8)
        ]
        y = mx.concatenate(chunks, axis=0)
    elif 37 <= m_rows < 128:
        pad = mx.zeros((128 - m_rows, k_dim), dtype=x.dtype)
        y = mx.quantized_matmul(
            mx.concatenate([x, pad], axis=0),
            w,
            scales=scales,
            biases=biases,
            transpose=True,
            group_size=group_size,
            bits=bits,
            mode=mode,
        )[:m_rows]
    else:
        y = mx.quantized_matmul(
            x,
            w,
            scales=scales,
            biases=biases,
            transpose=True,
            group_size=group_size,
            bits=bits,
            mode=mode,
        )

    if out_shape is not None:
        return y.reshape(out_shape[0], out_shape[1], y.shape[-1])
    return y


def install_m2_ultra_fast_paths(mx, generate_mod):
    """Install verified M2 Ultra Borealis fast paths once per worker process."""
    if not ENABLE_FAST_PATHS or _FAST_PATHS_STATE["installed"]:
        return
    nn = importlib.import_module("mlx.nn")

    # 1. Pure-GPU Zero-Join Vector RoPE: eliminates 72x/step blocking CPU-GPU JOINs
    #    (reason=rope_offset_vector) when BatchKVCache passes a 1D offset array.
    orig_rope_call = nn.RoPE.__call__

    def _fast_rope_call(self, x, offset=0):
        if (
            isinstance(offset, mx.array)
            and offset.ndim == 1
            and not self.traditional
            and x.ndim == 4
            and offset.shape[0] == x.shape[0]
        ):
            _, _, t_len, head_dim = x.shape
            dims = self.dims
            ck = (dims, float(self.base), float(self.scale), x.dtype)
            inv = _ROPE_INV_CACHE.get(ck)
            if inv is None:
                exps = mx.arange(0, dims, 2, dtype=mx.float32) / float(dims)
                inv = (1.0 / (float(self.base) ** exps)).astype(mx.float32)
                mx.eval(inv)
                _ROPE_INV_CACHE[ck] = inv
            sk = (_ROPE_FWD_STATE["epoch"], t_len, ck)
            if _ROPE_FWD_STATE["key"] == sk:
                cos, sin = _ROPE_FWD_STATE["cos"], _ROPE_FWD_STATE["sin"]
            else:
                pos = offset.astype(mx.float32)[:, None] + mx.arange(t_len, dtype=mx.float32)[None, :]
                if self.scale != 1.0:
                    pos = pos * self.scale
                freqs = pos[:, None, :, None] * inv[None, None, None, :]
                cos = mx.cos(freqs).astype(x.dtype)
                sin = mx.sin(freqs).astype(x.dtype)
                _ROPE_FWD_STATE["key"] = sk
                _ROPE_FWD_STATE["cos"] = cos
                _ROPE_FWD_STATE["sin"] = sin
            half = dims // 2
            if dims == head_dim:
                x1 = x[..., :half]
                x2 = x[..., half:]
                return mx.concatenate([x1 * cos - x2 * sin, x2 * cos + x1 * sin], axis=-1)
            x_rot = x[..., :dims]
            x_pass = x[..., dims:]
            x1 = x_rot[..., :half]
            x2 = x_rot[..., half:]
            return mx.concatenate([x1 * cos - x2 * sin, x2 * cos + x1 * sin, x_pass], axis=-1)
        return orig_rope_call(self, x, offset=offset)

    nn.RoPE.__call__ = _fast_rope_call
    _FAST_PATHS_STATE["zero_join_rope"] = True

    # 2. 2D CoopMat QuantizedLinear / QuantizedEmbedding.as_linear M-router.
    #    Leaves B=1, T=1 untouched on the native QMV fast path.
    orig_ql_call = nn.QuantizedLinear.__call__
    orig_qe_as_linear = nn.QuantizedEmbedding.as_linear

    def _fast_ql_call(self, x):
        if (
            (x.ndim == 3 and x.shape[0] == 1 and x.shape[1] == 1)
            or self.weight.ndim != 2
            or self.mode != "affine"
            or self.bits not in (4, 8)
        ):
            return orig_ql_call(self, x)
        y = _qmm_routed_2d(
            mx, x, self.weight, self.scales, self.get("biases"), self.group_size, self.bits, self.mode
        )
        if "bias" in self:
            y = y + self.bias
        return y

    def _fast_qe_as_linear(self, x):
        if (
            (x.ndim == 3 and x.shape[0] == 1 and x.shape[1] == 1)
            or self.weight.ndim != 2
            or self.mode != "affine"
            or self.bits not in (4, 8)
        ):
            return orig_qe_as_linear(self, x)
        return _qmm_routed_2d(
            mx, x, self.weight, self.scales, self.get("biases"), self.group_size, self.bits, self.mode
        )

    nn.QuantizedLinear.__call__ = _fast_ql_call
    nn.QuantizedEmbedding.as_linear = _fast_qe_as_linear
    _FAST_PATHS_STATE["coopmat_qlinear_router"] = True

    # 3. Zero-logsumexp + zero-list(logprobs) + zero-extract GenerationBatch._step.
    #    Eliminates B separate logprobs Slice submits/step and 36*B extract_cache submits.
    if hasattr(generate_mod, "GenerationBatch"):
        def _fast_gb_step(self):
            _reset_rope_fwd_epoch()
            self._current_tokens = self._next_tokens
            self._current_logprobs = self._next_logprobs
            inputs = self._current_tokens

            logits = self.model(inputs[:, None], cache=self.prompt_cache)
            logits = logits[:, -1, :]

            token_context = []
            if any(self.logits_processors):
                token_context = [
                    tc.update_and_fetch(inputs[i : i + 1])
                    for i, tc in enumerate(self._token_context)
                ]
                processed = []
                for e in range(len(self.uids)):
                    sl = logits[e : e + 1]
                    for processor in self.logits_processors[e]:
                        sl = processor(token_context[e], sl)
                    processed.append(sl)
                logits = mx.concatenate(processed, axis=0)

            if any(self.samplers):
                logprobs = logits - mx.logsumexp(logits, axis=-1, keepdims=True)
                all_samples = []
                for e in range(len(self.uids)):
                    sample_sampler = self.samplers[e] or self.fallback_sampler
                    all_samples.append(sample_sampler(logprobs[e : e + 1]))
                sampled = mx.concatenate(all_samples, axis=0)
            elif getattr(self.fallback_sampler, "_mlx_serve_raw_logits", False):
                sampled = self.fallback_sampler(logits)
            else:
                logprobs = logits - mx.logsumexp(logits, axis=-1, keepdims=True)
                sampled = self.fallback_sampler(logprobs)

            self._next_tokens = sampled
            self._next_logprobs = [None] * len(self.uids)
            mx.async_eval(self._next_tokens, token_context)

            mx.eval(inputs)
            inputs = inputs.tolist()
            for sti, ti in zip(self.tokens, inputs):
                sti.append(ti)
            return inputs, self._current_logprobs

        generate_mod.GenerationBatch._step = _fast_gb_step
        generate_mod.GenerationBatch.extract_cache = lambda self, idx: None
        _FAST_PATHS_STATE["zero_logprobs_batch"] = True

    if hasattr(generate_mod, "PromptCacheBatch") and hasattr(generate_mod.PromptCacheBatch, "prompt"):
        orig_pcb_prompt = generate_mod.PromptCacheBatch.prompt

        def _tracked_pcb_prompt(self, tokens):
            _reset_rope_fwd_epoch()
            return orig_pcb_prompt(self, tokens)

        generate_mod.PromptCacheBatch.prompt = _tracked_pcb_prompt

    _FAST_PATHS_STATE["installed"] = True


def _track_model_rope_epoch(model):
    """Invalidate per-forward RoPE cos/sin cache on every model.__call__."""
    if not ENABLE_FAST_PATHS:
        return
    cls = type(model)
    if getattr(cls, "_mlx_serve_rope_epoch_wrapped", False):
        return
    orig_call = cls.__call__

    def _wrapped_call(self, *args, **kwargs):
        _reset_rope_fwd_epoch()
        return orig_call(self, *args, **kwargs)

    cls.__call__ = _wrapped_call
    cls._mlx_serve_rope_epoch_wrapped = True


def _maybe_fuse_gate_up(mx, model):
    """Optional opt-in gate_proj+up_proj weight fusion for B=1 latency-critical workers."""
    if not ENABLE_FUSE_GATE_UP or not hasattr(model, "layers"):
        return
    nn = importlib.import_module("mlx.nn")

    class _FusedGateUpMlp(nn.Module):
        def __init__(self, mlp):
            super().__init__()
            g, u = mlp.gate_proj, mlp.up_proj
            self.gate_dim = g.weight.shape[0]
            self.group_size = g.group_size
            self.bits = g.bits
            self.mode = g.mode
            self.gu_weight = mx.concatenate([g.weight, u.weight], axis=0)
            self.gu_scales = mx.concatenate([g.scales, u.scales], axis=0)
            self.gu_biases = mx.concatenate([g.biases, u.biases], axis=0) if "biases" in g else None
            self.down_proj = mlp.down_proj
            mx.eval(self.gu_weight, self.gu_scales)
            if self.gu_biases is not None:
                mx.eval(self.gu_biases)

        def __call__(self, x):
            if x.ndim == 3 and x.shape[0] == 1 and x.shape[1] == 1:
                gu = mx.quantized_matmul(
                    x,
                    self.gu_weight,
                    scales=self.gu_scales,
                    biases=self.gu_biases,
                    transpose=True,
                    group_size=self.group_size,
                    bits=self.bits,
                    mode=self.mode,
                )
            else:
                gu = _qmm_routed_2d(
                    mx,
                    x,
                    self.gu_weight,
                    self.gu_scales,
                    self.gu_biases,
                    self.group_size,
                    self.bits,
                    self.mode,
                )
            return self.down_proj(nn.silu(gu[..., : self.gate_dim]) * gu[..., self.gate_dim :])

    fused = 0
    for layer in model.layers:
        mlp = getattr(layer, "mlp", None)
        if (
            mlp is not None
            and hasattr(mlp, "gate_proj")
            and hasattr(mlp, "up_proj")
            and hasattr(mlp, "down_proj")
            and isinstance(mlp.gate_proj, nn.QuantizedLinear)
            and isinstance(mlp.up_proj, nn.QuantizedLinear)
            and "bias" not in mlp.gate_proj
            and "bias" not in mlp.up_proj
            and mlp.gate_proj.group_size == mlp.up_proj.group_size
            and mlp.gate_proj.bits == mlp.up_proj.bits
            and mlp.gate_proj.mode == mlp.up_proj.mode
        ):
            layer.mlp = _FusedGateUpMlp(mlp)
            fused += 1
    if fused:
        _FAST_PATHS_STATE["fuse_gate_up"] = True
        sys.stderr.write(f"[mac-pro-mlx-serve] fused gate_proj+up_proj across {fused} MLP layers\n")
        sys.stderr.flush()


def physical_gpu():
    if (os.uname().sysname, os.uname().machine) != ("Linux", "aarch64"):
        raise RuntimeError("requires Linux AArch64")
    if importlib.metadata.version("mlx-omarchy") != MLX_VERSION:
        raise RuntimeError("requires the qualified mlx-fast v0.7.58 runtime")
    mx = importlib.import_module("mlx.core")
    device = mx.Device(mx.gpu, 0)
    if not mx.is_available(device):
        raise RuntimeError("no MLX GPU available")
    info = mx.device_info(device)
    if (
        info.get("simulated")
        or info.get("architecture") not in ("honeykrisp", "borealis")
        or "apple,t6022" not in info.get("chip_compatible", "").split()
        or "G14D" not in info.get("device_name", "")
    ):
        raise RuntimeError("requires physical Apple M2 Ultra Honeykrisp or Borealis GPU")
    mx.set_default_device(device)
    if mx.default_device() != device:
        raise RuntimeError("failed to select MLX GPU device")

    lib = ctypes.CDLL(
        str(Path(mx.__file__).resolve().parent / "lib/libmlx.so"),
        mode=os.RTLD_NOLOAD,
    )
    counter_type = ctypes.c_uint64 * TRACE_ABI_U64
    size = lib.mlx_omarchy_trace_snapshot_abi_size
    size.argtypes = []
    size.restype = ctypes.c_uint64
    if size() != ctypes.sizeof(counter_type):
        raise RuntimeError(f"unsupported MLX trace counter ABI: got {size()} bytes, expected {ctypes.sizeof(counter_type)}")
    snapshot = lib.mlx_omarchy_trace_snapshot
    snapshot.argtypes = [ctypes.POINTER(ctypes.c_uint64)]
    snapshot.restype = None

    def dispatches():
        counters = counter_type()
        snapshot(counters)
        return int(counters[4])

    return mx, info, dispatches


def normalize_messages(raw_messages):
    if not isinstance(raw_messages, list) or not raw_messages:
        raise ValueError("messages must be a non-empty list")
    normalized = []
    for msg in raw_messages:
        if not isinstance(msg, dict):
            raise ValueError("each message must be an object")
        role = msg.get("role")
        if not isinstance(role, str) or not role:
            raise ValueError("message role must be a non-empty string")
        content = msg.get("content", "")
        if content is None:
            text = ""
        elif isinstance(content, str):
            text = content
        elif isinstance(content, list):
            parts = []
            for item in content:
                if isinstance(item, str):
                    parts.append(item)
                elif isinstance(item, dict) and item.get("type") in ("text", "input_text"):
                    piece = item.get("text", "")
                    if isinstance(piece, str):
                        parts.append(piece)
            text = "".join(parts)
        else:
            raise ValueError("message content must be string, list, or null")
        normalized.append({"role": role, "content": text})
    return normalized


def parse_stops(raw_stop):
    if raw_stop is None:
        return []
    if isinstance(raw_stop, str):
        return [raw_stop] if raw_stop else []
    if isinstance(raw_stop, list):
        return [s for s in raw_stop if isinstance(s, str) and s]
    raise ValueError("stop must be a string or list of strings")


def match_length(prompt, saved):
    limit = min(len(saved), len(prompt) - 1)
    n = 0
    while n < limit and prompt[n] == saved[n]:
        n += 1
    return n - (n % CHUNK)


def trim_to(cache_api, layers, before, after):
    if not layers or any(layer.offset != before for layer in layers):
        raise RuntimeError("unexpected KV offset; refusing to reuse state")
    if before > after and cache_api.trim_prompt_cache(layers, before - after) != before - after:
        raise RuntimeError("KV trim failed")
    if any(layer.offset != after for layer in layers):
        raise RuntimeError("KV layers disagree after trim")


def apply_stop_sequences(text, stops):
    earliest = None
    for stop in stops:
        idx = text.find(stop)
        if idx != -1 and (earliest is None or idx < earliest):
            earliest = idx
    if earliest is None:
        return text, False
    return text[:earliest], True


class MLXEngine:
    def __init__(
        self,
        mx,
        gpu_info,
        dispatches,
        model,
        tokenizer,
        generate_mod,
        cache_mod,
        sample_mod,
        model_id,
        max_context,
        default_max_tokens,
        kv_cache_dir=None,
        gpu_lock=None,
        draft_model=None,
        num_draft_tokens=3,
    ):
        self.mx = mx
        self.gpu_info = gpu_info
        self.dispatches = dispatches
        self.model = model
        self.tokenizer = tokenizer
        self.generate_mod = generate_mod
        self.cache_mod = cache_mod
        self.sample_mod = sample_mod
        self.model_id = model_id
        self.max_context = max_context
        self.default_max_tokens = default_max_tokens
        self.created_ts = int(time.time())
        self.lock = gpu_lock if gpu_lock is not None else threading.Lock()
        self.draft_model = draft_model
        self.num_draft_tokens = max(1, int(num_draft_tokens))
        self.saved = []
        self.kv_cache_dir = Path(kv_cache_dir) if kv_cache_dir else None
        self.disk_index = {}
        self.ram_kv_hits = 0
        self.disk_kv_hits = 0
        probe_cache = self.cache_mod.make_prompt_cache(self.model)
        self.supports_prefix_cache = bool(self.cache_mod.can_trim_prompt_cache(probe_cache))
        del probe_cache
        _track_model_rope_epoch(self.model)
        _maybe_fuse_gate_up(self.mx, self.model)
        if self.kv_cache_dir is not None and self.supports_prefix_cache:
            self.kv_cache_dir.mkdir(parents=True, exist_ok=True)
            self._load_disk_index()

    def _fast_generate_step(self, prompt_tokens, max_tokens, sampler, prompt_cache):
        """Zero-logsumexp, single-pass prefill, zero-clear_cache(0) B=1 decode generator.

        Eliminates 4 wasted Vulkan dispatches/token (logsumexp over 151k vocab),
        avoids the extra split prefill forward pass on prompts <= PREFILL_STEP_SIZE,
        and avoids flushing the Vulkan buffer pool on token 0.
        """
        if max_tokens <= 0:
            return
        mx = self.mx
        prompt_arr = mx.array(prompt_tokens, dtype=mx.int32)
        total = len(prompt_tokens)
        pos = 0

        def _sample(logits):
            if sampler is None:
                return mx.argmax(logits, axis=-1)
            logprobs = logits - mx.logsumexp(logits, axis=-1, keepdims=True)
            return sampler(logprobs)

        with mx.stream(self.generate_mod.generation_stream):
            while total - pos > PREFILL_STEP_SIZE:
                self.model(prompt_arr[None, pos : pos + PREFILL_STEP_SIZE], cache=prompt_cache)
                mx.eval([c.state for c in prompt_cache])
                pos += PREFILL_STEP_SIZE
                mx.clear_cache()

            logits = self.model(prompt_arr[None, pos:], cache=prompt_cache)[:, -1, :]
            y = _sample(logits)
            mx.async_eval(y)

            n = 0
            while n < max_tokens:
                next_y = None
                if n + 1 < max_tokens:
                    next_logits = self.model(y[:, None], cache=prompt_cache)[:, -1, :]
                    next_y = _sample(next_logits)
                    mx.async_eval(next_y)
                if n > 0 and n % 256 == 0:
                    mx.clear_cache()
                yield y.item(), None
                n += 1
                y = next_y

    def _disk_key(self, tokens):
        h = hashlib.sha256()
        h.update(self.model_id.encode("utf-8"))
        h.update(b"\0")
        h.update(",".join(str(t) for t in tokens).encode("ascii"))
        return h.hexdigest()[:24]

    def _load_disk_index(self):
        if self.kv_cache_dir is None:
            return
        loaded = 0
        for meta_path in sorted(self.kv_cache_dir.glob("*.meta.json")):
            if meta_path.name.startswith(".tmp-"):
                continue
            try:
                meta = json.loads(meta_path.read_text(encoding="utf-8"))
                if meta.get("model_id") != self.model_id:
                    continue
                tokens = meta.get("tokens")
                if not isinstance(tokens, list) or len(tokens) < MIN_DISK_KV_TOKENS:
                    continue
                key = meta_path.name[: -len(".meta.json")]
                st_path = self.kv_cache_dir / f"{key}.safetensors"
                if not st_path.is_file():
                    continue
                nbytes = st_path.stat().st_size
                self.disk_index[key] = {
                    "tokens": tuple(int(t) for t in tokens),
                    "path": st_path,
                    "meta_path": meta_path,
                    "nbytes": nbytes,
                    "last_used": float(meta.get("last_used", st_path.stat().st_mtime)),
                }
                loaded += 1
            except Exception:
                continue
        if loaded:
            total_mb = sum(e["nbytes"] for e in self.disk_index.values()) / (1024**2)
            sys.stderr.write(
                f"[mac-pro-mlx-serve] indexed {loaded} persistent NVMe KV cache entries ({total_mb:.1f} MiB) from {self.kv_cache_dir}\n"
            )
            sys.stderr.flush()

    def _evict_disk_kv(self):
        total_bytes = sum(e["nbytes"] for e in self.disk_index.values())
        while (len(self.disk_index) > MAX_DISK_KV_ENTRIES or total_bytes > MAX_DISK_KV_BYTES) and self.disk_index:
            oldest_key = min(self.disk_index, key=lambda k: self.disk_index[k]["last_used"])
            entry = self.disk_index.pop(oldest_key)
            total_bytes -= entry["nbytes"]
            for p in (entry["path"], entry["meta_path"]):
                try:
                    p.unlink(missing_ok=True)
                except OSError:
                    pass

    def _save_disk_kv(self, tokens, layers):
        if self.kv_cache_dir is None or len(tokens) < MIN_DISK_KV_TOKENS:
            return
        key = self._disk_key(tokens)
        now = time.time()
        if key in self.disk_index:
            self.disk_index[key]["last_used"] = now
            return
        st_path = self.kv_cache_dir / f"{key}.safetensors"
        meta_path = self.kv_cache_dir / f"{key}.meta.json"
        pid = os.getpid()
        tmp_st = self.kv_cache_dir / f".tmp-{key}-{pid}.safetensors"
        tmp_meta = self.kv_cache_dir / f".tmp-{key}-{pid}.meta.json"
        try:
            self.cache_mod.save_prompt_cache(
                str(tmp_st),
                layers,
                metadata={"model_id": self.model_id, "num_tokens": str(len(tokens))},
            )
            nbytes = tmp_st.stat().st_size
            if nbytes > MAX_DISK_KV_BYTES:
                tmp_st.unlink(missing_ok=True)
                return
            os.replace(tmp_st, st_path)
            meta_payload = {
                "model_id": self.model_id,
                "tokens": list(tokens),
                "nbytes": nbytes,
                "last_used": now,
            }
            tmp_meta.write_text(json.dumps(meta_payload), encoding="utf-8")
            os.replace(tmp_meta, meta_path)
            self.disk_index[key] = {
                "tokens": tokens,
                "path": st_path,
                "meta_path": meta_path,
                "nbytes": nbytes,
                "last_used": now,
            }
            self._evict_disk_kv()
        except Exception as exc:
            sys.stderr.write(f"[mac-pro-mlx-serve] warn: failed to persist NVMe KV cache {key}: {exc}\n")
            sys.stderr.flush()
            for p in (tmp_st, tmp_meta):
                try:
                    p.unlink(missing_ok=True)
                except OSError:
                    pass

    def _load_disk_kv(self, key, target_reused):
        entry = self.disk_index.get(key)
        if entry is None:
            return None
        try:
            layers = self.cache_mod.load_prompt_cache(str(entry["path"]))
            if not layers:
                return None
            actual_offset = layers[0].offset
            trim_to(self.cache_mod, layers, actual_offset, target_reused)
            entry["last_used"] = time.time()
            return layers
        except Exception as exc:
            sys.stderr.write(f"[mac-pro-mlx-serve] warn: failed to reload NVMe KV cache {key}: {exc}\n")
            sys.stderr.flush()
            return None

    def encode_prompt(self, messages):
        try:
            tokens = self.tokenizer.apply_chat_template(
                messages,
                tokenize=True,
                add_generation_prompt=True,
                enable_thinking=False,
            )
        except TypeError:
            tokens = self.tokenizer.apply_chat_template(
                messages,
                tokenize=True,
                add_generation_prompt=True,
            )
        if not isinstance(tokens, list):
            tokens = list(tokens)
        return [int(t) for t in tokens]

    def flush_disk_save(self, pending):
        if pending is None:
            return
        prompt_prefix, layers = pending
        with self.lock:
            self._save_disk_kv(prompt_prefix, layers)

    def generate(self, messages, max_tokens, temperature, top_p, stops, on_delta=None):
        prompt = self.encode_prompt(messages)
        if not prompt:
            raise ValueError("encoded prompt is empty")
        if len(prompt) >= self.max_context:
            raise ValueError(f"prompt length {len(prompt)} exceeds max context {self.max_context}")
        effective_max = min(max_tokens, self.max_context - len(prompt))

        sampler = None
        if temperature > 0.0:
            sampler = self.sample_mod.make_sampler(temp=float(temperature), top_p=float(top_p))

        pending_disk_save = None
        with self.lock:
            reused = 0
            kv_source = "cold"
            layers = None
            if self.supports_prefix_cache:
                ram_reused, ram_match = 0, None
                for i, entry in enumerate(self.saved):
                    length = match_length(prompt, entry[0])
                    if length and length >= ram_reused:
                        ram_reused, ram_match = length, i

                disk_reused, disk_match = 0, None
                for key, entry in self.disk_index.items():
                    length = match_length(prompt, entry["tokens"])
                    if length and length > disk_reused:
                        disk_reused, disk_match = length, key

                if ram_match is not None and ram_reused >= disk_reused:
                    saved_ids, layers, _ = self.saved.pop(ram_match)
                    trim_to(self.cache_mod, layers, len(saved_ids), ram_reused)
                    reused = ram_reused
                    kv_source = "ram"
                    self.ram_kv_hits += 1
                elif disk_match is not None:
                    layers = self._load_disk_kv(disk_match, disk_reused)
                    if layers is not None:
                        reused = disk_reused
                        kv_source = "nvme"
                        self.disk_kv_hits += 1
            if layers is None:
                layers = self.cache_mod.make_prompt_cache(self.model)

            trace_before = self.dispatches()
            ids = []
            detok = self.tokenizer.detokenizer
            detok.reset()
            emitted_text = ""
            pending_text = ""
            finish_reason = "length"
            max_stop_len = max((len(s) for s in stops), default=0)

            use_spec = self.draft_model is not None and reused == 0
            if use_spec:
                draft_cache = self.cache_mod.make_prompt_cache(self.draft_model)
                steps = self.generate_mod.speculative_generate_step(
                    self.mx.array(prompt, dtype=self.mx.int32),
                    self.model,
                    self.draft_model,
                    num_draft_tokens=self.num_draft_tokens,
                    max_tokens=effective_max,
                    sampler=sampler,
                    prompt_cache=layers + draft_cache,
                    prefill_step_size=PREFILL_STEP_SIZE,
                )
            elif ENABLE_FAST_PATHS:
                steps = self._fast_generate_step(
                    prompt[reused:],
                    max_tokens=effective_max,
                    sampler=sampler,
                    prompt_cache=layers,
                )
            else:
                steps = self.generate_mod.generate_step(
                    self.mx.array(prompt[reused:], dtype=self.mx.int32),
                    self.model,
                    max_tokens=effective_max,
                    sampler=sampler,
                    prefill_step_size=PREFILL_STEP_SIZE,
                    prompt_cache=layers,
                )
            try:
                for step_item in steps:
                    token = step_item[0]
                    tok_id = int(token)
                    ids.append(tok_id)
                    if tok_id in self.tokenizer.eos_token_ids:
                        finish_reason = "stop"
                        break
                    detok.add_token(tok_id)
                    piece = detok.last_segment
                    if not piece:
                        continue
                    pending_text += piece
                    if stops:
                        trimmed, hit = apply_stop_sequences(pending_text, stops)
                        if hit:
                            if trimmed and on_delta is not None:
                                on_delta(trimmed)
                            emitted_text += trimmed
                            pending_text = ""
                            finish_reason = "stop"
                            break
                        safe_len = len(pending_text) - max_stop_len
                        if safe_len > 0:
                            chunk = pending_text[:safe_len]
                            pending_text = pending_text[safe_len:]
                            if on_delta is not None:
                                on_delta(chunk)
                            emitted_text += chunk
                    else:
                        if on_delta is not None:
                            on_delta(pending_text)
                        emitted_text += pending_text
                        pending_text = ""
                else:
                    if len(ids) < effective_max:
                        finish_reason = "stop"
            finally:
                steps.close()
                self.mx.synchronize(self.generate_mod.generation_stream)

            if finish_reason != "stop" or not stops:
                detok.finalize()
                tail = detok.last_segment
                if tail:
                    pending_text += tail
            if pending_text:
                if stops:
                    trimmed, hit = apply_stop_sequences(pending_text, stops)
                    if hit:
                        finish_reason = "stop"
                    pending_text = trimmed
                if pending_text:
                    if on_delta is not None:
                        on_delta(pending_text)
                    emitted_text += pending_text

            vk_dispatches = self.dispatches() - trace_before
            if ids and vk_dispatches <= 0:
                raise RuntimeError("no physical Vulkan compute dispatch observed")

            keep = len(prompt) - 1
            if self.supports_prefix_cache and layers is not None and keep >= CHUNK:
                try:
                    actual_offset = layers[0].offset
                    if actual_offset >= keep:
                        trim_to(self.cache_mod, layers, actual_offset, keep)
                        prompt_prefix = tuple(prompt[:keep])
                        if self.kv_cache_dir is not None and (keep - reused) >= MIN_DISK_KV_TOKENS:
                            pending_disk_save = (prompt_prefix, layers)
                        allocated = sum(layer.nbytes for layer in layers)
                        if allocated <= MAX_KV_BYTES:
                            kv_bytes = sum(entry[2] for entry in self.saved)
                            while len(self.saved) >= MAX_KV_ENTRIES or kv_bytes + allocated > MAX_KV_BYTES:
                                kv_bytes -= self.saved.pop(0)[2]
                            self.saved.append((prompt_prefix, layers, allocated))
                except Exception:
                    pass

            return {
                "content": emitted_text,
                "finish_reason": finish_reason,
                "prompt_tokens": len(prompt),
                "completion_tokens": len(ids),
                "reused_tokens": reused,
                "kv_cache_source": kv_source,
                "vulkan_dispatches": vk_dispatches,
                "pending_disk_save": pending_disk_save,
            }

    def generate_batch(
        self,
        batch_items,
        temperature=0.0,
        top_p=1.0,
        completion_batch_size=None,
        prefill_batch_size=None,
    ):
        if not batch_items:
            raise ValueError("requests must be a non-empty list")
        if len(batch_items) > MAX_BATCH_REQUESTS:
            raise ValueError(f"batch size {len(batch_items)} exceeds limit {MAX_BATCH_REQUESTS}")

        encoded_prompts = []
        max_tokens_list = []
        for idx, item in enumerate(batch_items):
            prompt = self.encode_prompt(item["messages"])
            if not prompt:
                raise ValueError(f"request[{idx}] encoded prompt is empty")
            if len(prompt) >= self.max_context:
                raise ValueError(f"request[{idx}] prompt length {len(prompt)} exceeds max context {self.max_context}")
            effective_max = min(item["max_tokens"], self.max_context - len(prompt))
            encoded_prompts.append(prompt)
            max_tokens_list.append(effective_max)

        if temperature > 0.0:
            sampler = self.sample_mod.make_sampler(temp=float(temperature), top_p=float(top_p))
        else:
            def _greedy_sampler(logits):
                return self.mx.argmax(logits, axis=-1)

            _greedy_sampler._mlx_serve_raw_logits = True
            sampler = _greedy_sampler

        eff_completion_bs = (
            len(batch_items)
            if completion_batch_size is None
            else max(1, min(int(completion_batch_size), MAX_BATCH_REQUESTS))
        )
        eff_prefill_bs = (
            eff_completion_bs
            if prefill_batch_size is None
            else max(1, min(int(prefill_batch_size), MAX_BATCH_REQUESTS))
        )

        with self.lock:
            trace_before = self.dispatches()
            t0 = time.monotonic()
            resp = self.generate_mod.batch_generate(
                self.model,
                self.tokenizer,
                prompts=encoded_prompts,
                max_tokens=max_tokens_list,
                verbose=False,
                sampler=sampler,
                completion_batch_size=eff_completion_bs,
                prefill_batch_size=eff_prefill_bs,
                prefill_step_size=PREFILL_STEP_SIZE,
            )
            self.mx.synchronize(self.generate_mod.generation_stream)
            wall_ms = (time.monotonic() - t0) * 1000.0
            vk_dispatches = self.dispatches() - trace_before
            if resp.stats.generation_tokens > 0 and vk_dispatches <= 0:
                raise RuntimeError("no physical Vulkan compute dispatch observed in batch_generate")

            created = int(time.time())
            items_out = []
            for idx, (raw_text, item, prompt_toks, max_tok) in enumerate(
                zip(resp.texts, batch_items, encoded_prompts, max_tokens_list)
            ):
                stops = item["stops"]
                if stops:
                    text, hit_stop = apply_stop_sequences(raw_text, stops)
                else:
                    text, hit_stop = raw_text, False
                comp_toks = len(self.tokenizer.encode(text, add_special_tokens=False)) if text else 0
                finish_reason = "stop" if hit_stop or comp_toks < max_tok else "length"
                items_out.append(
                    {
                        "index": idx,
                        "id": f"chatcmpl-{uuid.uuid4().hex}",
                        "object": "chat.completion",
                        "created": created,
                        "model": self.model_id,
                        "choices": [
                            {
                                "index": 0,
                                "message": {
                                    "role": "assistant",
                                    "content": text,
                                },
                                "finish_reason": finish_reason,
                            }
                        ],
                        "usage": {
                            "prompt_tokens": len(prompt_toks),
                            "completion_tokens": comp_toks,
                            "total_tokens": len(prompt_toks) + comp_toks,
                        },
                    }
                )

            return {
                "object": "list",
                "model": self.model_id,
                "data": items_out,
                "stats": {
                    "batch_size": len(items_out),
                    "prompt_tokens": int(resp.stats.prompt_tokens),
                    "prompt_tps": round(float(resp.stats.prompt_tps), 2),
                    "generation_tokens": int(resp.stats.generation_tokens),
                    "generation_tps": round(float(resp.stats.generation_tps), 2),
                    "peak_memory_gb": round(float(resp.stats.peak_memory), 3),
                    "wall_ms": round(wall_ms, 2),
                    "vulkan_dispatches": vk_dispatches,
                },
            }


class GpuActor:
    """Dedicated single-thread executor for all mlx-omarchy Vulkan GPU calls.

    libmlx.so keeps per-thread Vulkan command/stream state; running physical_gpu(),
    lm.load(), generate_step(), batch_generate(), and save_prompt_cache() strictly on
    one OS thread eliminates cross-thread SIGSEGV when serving multiple resident models.
    """

    def __init__(self):
        self._q = queue.Queue()
        self._thread = threading.Thread(target=self._loop, name="mlx-gpu-actor", daemon=True)
        self._thread.start()

    def _loop(self):
        while True:
            item = self._q.get()
            if item is None:
                return
            fn, args, kwargs, done, box = item
            try:
                box["value"] = fn(*args, **kwargs)
            except BaseException as exc:
                box["error"] = exc
            finally:
                if done is not None:
                    done.set()

    def run(self, fn, *args, **kwargs):
        if threading.current_thread() is self._thread:
            return fn(*args, **kwargs)
        done = threading.Event()
        box = {}
        self._q.put((fn, args, kwargs, done, box))
        done.wait()
        if "error" in box:
            raise box["error"]
        return box.get("value")

    def submit_async(self, fn, *args, **kwargs):
        self._q.put((fn, args, kwargs, None, {}))


class SubprocessWorker:
    """Isolated per-model mlx-serve worker process on loopback TCP.

    Gives every extra model its own Vulkan context, libmlx.so graph-folder state,
    per-model MLX_OMARCHY_* env overrides (e.g. MLX_OMARCHY_FOLD=0 for qwen3_moe,
    MLX_OMARCHY_FOLD=1 for qwen3_5_moe), fault isolation, and concurrent Borealis
    GPU scheduling across multiple resident models.
    """

    def __init__(self, spec, vendor_site, kv_cache_dir, port):
        self.spec = spec
        self.vendor_site = vendor_site
        self.kv_cache_dir = kv_cache_dir
        self.port = port
        self.proc = None
        self.lock = threading.Lock()
        self.ready = False

    def is_alive(self):
        return self.proc is not None and self.proc.poll() is None

    def _probe_health(self, timeout=2.0):
        conn = None
        try:
            conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=timeout)
            conn.request("GET", "/health")
            resp = conn.getresponse()
            body = resp.read()
            if resp.status == 200:
                return json.loads(body.decode("utf-8"))
        except Exception:
            return None
        finally:
            if conn is not None:
                try:
                    conn.close()
                except Exception:
                    pass
        return None

    def ensure_started(self, wait_timeout=120.0):
        with self.lock:
            if self.is_alive() and self.ready:
                return
            if not self.is_alive():
                env = os.environ.copy()
                env.pop("MLX_SERVE_MODELS_CONFIG", None)
                env.pop("MLX_SERVE_MODEL_DIR", None)
                env.pop("MLX_SERVE_MODEL_ID", None)
                for k, v in self.spec.get("env", {}).items():
                    env[str(k)] = str(v)
                cmd = [
                    sys.executable,
                    "-IB",
                    str(Path(__file__).resolve()),
                    "--worker",
                    "--vendor-site",
                    str(self.vendor_site),
                    "--model-dir",
                    str(self.spec["path"]),
                    "--model-id",
                    self.spec["id"],
                    "--host",
                    "127.0.0.1",
                    "--port",
                    str(self.port),
                    "--max-context",
                    str(self.spec["max_context"]),
                    "--max-tokens",
                    str(self.spec["default_max_tokens"]),
                ]
                if self.kv_cache_dir:
                    cmd.extend(["--kv-cache-dir", str(self.kv_cache_dir)])
                sys.stderr.write(
                    f"[mac-pro-mlx-serve] spawning isolated worker for {self.spec['id']} on 127.0.0.1:{self.port} "
                    f"(env_overrides={self.spec.get('env', {})})\n"
                )
                sys.stderr.flush()
                self.proc = subprocess.Popen(cmd, env=env)
                self.ready = False

            deadline = time.monotonic() + wait_timeout
            while time.monotonic() < deadline:
                if not self.is_alive():
                    rc = self.proc.poll()
                    raise RuntimeError(f"worker for {self.spec['id']} exited prematurely with status {rc}")
                if self._probe_health(timeout=2.0) is not None:
                    self.ready = True
                    return
                time.sleep(0.25)
            raise RuntimeError(f"timed out waiting for worker {self.spec['id']} on 127.0.0.1:{self.port}")

    def health(self):
        if not self.is_alive():
            self.ready = False
            return {"loaded": False, "port": self.port, "pid": None}
        info = self._probe_health(timeout=1.5)
        if info is None:
            return {"loaded": False, "starting": True, "port": self.port, "pid": self.proc.pid}
        self.ready = True
        return {
            "loaded": True,
            "isolated_worker": True,
            "port": self.port,
            "pid": self.proc.pid,
            "active_memory_gb": info.get("active_memory_gb"),
            "peak_memory_gb": info.get("peak_memory_gb"),
            "supports_prefix_cache": info.get("models", {}).get(self.spec["id"], {}).get("supports_prefix_cache"),
            "kv_entries": info.get("kv_entries", 0),
            "kv_bytes": info.get("kv_bytes", 0),
            "disk_kv_entries": info.get("disk_kv_entries", 0),
            "disk_kv_bytes": info.get("disk_kv_bytes", 0),
            "ram_kv_hits": info.get("ram_kv_hits", 0),
            "disk_kv_hits": info.get("disk_kv_hits", 0),
        }

    def stop(self):
        proc = self.proc
        if proc is None or proc.poll() is not None:
            return
        try:
            proc.terminate()
            proc.wait(timeout=10)
        except Exception:
            try:
                proc.kill()
            except Exception:
                pass


class ModelRegistry:
    def __init__(
        self,
        actor,
        mx,
        gpu_info,
        dispatches,
        lm_mod,
        generate_mod,
        cache_mod,
        sample_mod,
        kv_cache_dir,
        default_engine,
        vendor_site=None,
        base_port=13305,
    ):
        self.actor = actor
        self.mx = mx
        self.gpu_info = gpu_info
        self.dispatches = dispatches
        self.lm_mod = lm_mod
        self.generate_mod = generate_mod
        self.cache_mod = cache_mod
        self.sample_mod = sample_mod
        self.kv_cache_dir = kv_cache_dir
        self.vendor_site = vendor_site
        self.base_port = base_port
        self.gpu_lock = default_engine.lock
        self.reg_lock = threading.Lock()
        self.default_id = default_engine.model_id
        self.created_ts = default_engine.created_ts
        self.specs = {
            default_engine.model_id: {
                "id": default_engine.model_id,
                "path": None,
                "preload": True,
                "max_context": default_engine.max_context,
                "default_max_tokens": default_engine.default_max_tokens,
            }
        }
        self.engines = {default_engine.model_id: default_engine}
        self.workers = {}
        self._mem_snapshot = {
            "active_memory_gb": round(self.mx.get_active_memory() / 1024**3, 3),
            "peak_memory_gb": round(self.mx.get_peak_memory() / 1024**3, 3),
            "memory_limit_gb": round(self.mx.get_memory_limit() / 1024**3, 3),
        }

    def _refresh_mem_snapshot(self):
        self._mem_snapshot = {
            "active_memory_gb": round(self.mx.get_active_memory() / 1024**3, 3),
            "peak_memory_gb": round(self.mx.get_peak_memory() / 1024**3, 3),
            "memory_limit_gb": round(self.mx.get_memory_limit() / 1024**3, 3),
        }

    def register_from_config(self, config_path):
        if not config_path or not config_path.is_file():
            return
        try:
            cfg = json.loads(config_path.read_text(encoding="utf-8"))
        except Exception as exc:
            sys.stderr.write(f"[mac-pro-mlx-serve] warn: failed to parse {config_path}: {exc}\n")
            sys.stderr.flush()
            return
        entries = cfg.get("models", []) if isinstance(cfg, dict) else []
        preload_workers = []
        next_port = self.base_port + 1
        for entry in entries:
            if not isinstance(entry, dict):
                continue
            mid = entry.get("id")
            mpath = entry.get("path")
            if not isinstance(mid, str) or not mid or not isinstance(mpath, str) or not mpath:
                continue
            p = Path(mpath)
            cfg_file = p / "config.json"
            if not (p.is_dir() and cfg_file.is_file()):
                sys.stderr.write(f"[mac-pro-mlx-serve] warn: skipping unregistered/incomplete model {mid} at {mpath}\n")
                sys.stderr.flush()
                continue
            if mid in self.specs:
                continue
            worker_env = dict(entry.get("env") or {})
            try:
                mcfg = json.loads(cfg_file.read_text(encoding="utf-8"))
                # Shift-left guard: omarchy-mlx v0.7.58 MLX_OMARCHY_FOLD=1 segfaults on qwen3_moe
                # across varying prompt shapes; FOLD=0 is both crash-free and faster on qwen3_moe.
                if mcfg.get("model_type") == "qwen3_moe" and "MLX_OMARCHY_FOLD" not in worker_env:
                    worker_env["MLX_OMARCHY_FOLD"] = "0"
            except Exception:
                pass
            spec = {
                "id": mid,
                "path": p.resolve(),
                "preload": bool(entry.get("preload", False)),
                "max_context": int(entry.get("max_context", 32768)),
                "default_max_tokens": int(entry.get("default_max_tokens", 4096)),
                "env": worker_env,
            }
            self.specs[mid] = spec
            worker = SubprocessWorker(spec, self.vendor_site, self.kv_cache_dir, next_port)
            next_port += 1
            self.workers[mid] = worker
            if spec["preload"]:
                preload_workers.append(worker)
            sys.stderr.write(
                f"[mac-pro-mlx-serve] registered isolated worker model {mid} ({spec['path']}, port={worker.port}, preload={spec['preload']})\n"
            )
            sys.stderr.flush()

        if preload_workers:
            def _preload_all():
                for w in preload_workers:
                    try:
                        w.ensure_started()
                    except Exception as exc:
                        sys.stderr.write(f"[mac-pro-mlx-serve] warn: preload failed for {w.spec['id']}: {exc}\n")
                        sys.stderr.flush()

            threading.Thread(target=_preload_all, name="mlx-worker-preload", daemon=True).start()

    def stop_all_workers(self):
        for w in self.workers.values():
            w.stop()

    def resolve_id(self, requested):
        if not requested or not isinstance(requested, str):
            return self.default_id
        if requested in self.specs:
            return requested
        for mid in self.specs:
            if mid.split("/")[-1] == requested:
                return mid
        return self.default_id

    def get_spec(self, requested=None):
        return self.specs[self.resolve_id(requested)]

    def get_worker(self, model_id):
        return self.workers.get(model_id)

    def run_generate(self, requested, messages, max_tokens, temperature, top_p, stops, on_delta=None):
        def _op():
            engine = self.engines[self.default_id]
            res = engine.generate(messages, max_tokens, temperature, top_p, stops, on_delta=on_delta)
            self._refresh_mem_snapshot()
            return engine, res

        return self.actor.run(_op)

    def schedule_disk_save(self, engine, pending):
        if pending is None:
            return
        self.actor.submit_async(engine.flush_disk_save, pending)

    def run_batch(self, requested, batch_items, temperature, top_p, completion_batch_size, prefill_batch_size):
        def _op():
            engine = self.engines[self.default_id]
            res = engine.generate_batch(
                batch_items,
                temperature=temperature,
                top_p=top_p,
                completion_batch_size=completion_batch_size,
                prefill_batch_size=prefill_batch_size,
            )
            self._refresh_mem_snapshot()
            return res

        return self.actor.run(_op)

    def list_models(self):
        items = []
        for mid in self.specs:
            if mid in self.engines:
                loaded = True
            else:
                w = self.workers.get(mid)
                loaded = bool(w and w.is_alive() and w.ready)
            items.append(
                {
                    "id": mid,
                    "object": "model",
                    "created": self.created_ts,
                    "owned_by": "britton-mac-pro",
                    "loaded": loaded,
                }
            )
        return items

    def health_payload(self):
        default = self.engines[self.default_id]
        snap = self._mem_snapshot
        total_active_gb = snap["active_memory_gb"]
        models_info = {
            self.default_id: {
                "loaded": True,
                "isolated_worker": False,
                "active_memory_gb": snap["active_memory_gb"],
                "supports_prefix_cache": default.supports_prefix_cache,
                "kv_entries": len(default.saved),
                "kv_bytes": sum(entry[2] for entry in default.saved),
                "disk_kv_entries": len(default.disk_index),
                "disk_kv_bytes": sum(entry["nbytes"] for entry in default.disk_index.values()),
                "ram_kv_hits": default.ram_kv_hits,
                "disk_kv_hits": default.disk_kv_hits,
            }
        }
        for mid, w in self.workers.items():
            wh = w.health()
            models_info[mid] = wh
            if isinstance(wh.get("active_memory_gb"), (int, float)):
                total_active_gb = round(total_active_gb + wh["active_memory_gb"], 3)
        return {
            "status": "ok",
            "model": default.model_id,
            "device": self.gpu_info.get("device_name", "unknown"),
            "driver": self.gpu_info.get("driver", "unknown"),
            "mlx_version": MLX_VERSION,
            "active_memory_gb": snap["active_memory_gb"],
            "total_active_memory_gb": total_active_gb,
            "peak_memory_gb": snap["peak_memory_gb"],
            "memory_limit_gb": snap["memory_limit_gb"],
            "kv_entries": len(default.saved),
            "kv_bytes": sum(entry[2] for entry in default.saved),
            "disk_kv_dir": str(default.kv_cache_dir) if default.kv_cache_dir is not None else None,
            "disk_kv_entries": len(default.disk_index),
            "disk_kv_bytes": sum(entry["nbytes"] for entry in default.disk_index.values()),
            "ram_kv_hits": default.ram_kv_hits,
            "disk_kv_hits": default.disk_kv_hits,
            "batch_endpoint": True,
            "max_batch_requests": MAX_BATCH_REQUESTS,
            "kv_chunk": CHUNK,
            "fast_paths": dict(_FAST_PATHS_STATE),
            "models": models_info,
        }


class FastThreadingHTTPServer(ThreadingHTTPServer):
    """Low-latency HTTP server with 128-entry backlog and TCP_NODELAY on SSE sockets."""

    request_queue_size = 128
    allow_reuse_address = True

    def get_request(self):
        conn, addr = super().get_request()
        try:
            conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        except OSError:
            pass
        return conn, addr


def make_handler(registry):
    class OpenAIHandler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):
            sys.stderr.write(f"[mac-pro-mlx-serve] {self.address_string()} - {fmt % args}\n")
            sys.stderr.flush()

        def send_json(self, status, payload):
            body = json.dumps(payload, ensure_ascii=False, allow_nan=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(body)
            self.wfile.flush()

        def do_GET(self):
            path = self.path.split("?", 1)[0]
            if path == "/health":
                self.send_json(HTTPStatus.OK, registry.health_payload())
                return
            if path == "/v1/models":
                self.send_json(
                    HTTPStatus.OK,
                    {
                        "object": "list",
                        "data": registry.list_models(),
                    },
                )
                return
            self.send_json(HTTPStatus.NOT_FOUND, {"error": {"message": f"unknown path: {path}", "type": "invalid_request_error"}})

        def _handle_batch(self, req):
            spec = registry.get_spec(req.get("model"))
            raw_requests = req.get("requests")
            if not isinstance(raw_requests, list) or not raw_requests:
                self.send_json(HTTPStatus.BAD_REQUEST, {"error": {"message": "requests must be a non-empty list", "type": "invalid_request_error"}})
                return
            if len(raw_requests) > MAX_BATCH_REQUESTS:
                self.send_json(
                    HTTPStatus.BAD_REQUEST,
                    {"error": {"message": f"requests length {len(raw_requests)} exceeds max {MAX_BATCH_REQUESTS}", "type": "invalid_request_error"}},
                )
                return
            try:
                default_batch_max = req.get("max_completion_tokens", req.get("max_tokens", spec["default_max_tokens"]))
                if default_batch_max is None:
                    default_batch_max = spec["default_max_tokens"]
                default_batch_max = min(int(default_batch_max), spec["default_max_tokens"])
                if default_batch_max <= 0:
                    raise ValueError("max_tokens must be positive")
                temperature = float(req.get("temperature", 0.0) or 0.0)
                if temperature < 0.0:
                    raise ValueError("temperature must be non-negative")
                top_p = float(req.get("top_p", 1.0) if req.get("top_p") is not None else 1.0)
                default_bs = min(len(raw_requests), MAX_BATCH_REQUESTS)
                completion_batch_size = int(req.get("completion_batch_size", default_bs))
                prefill_batch_size = int(req.get("prefill_batch_size", completion_batch_size))
                batch_items = []
                for idx, sub in enumerate(raw_requests):
                    if not isinstance(sub, dict):
                        raise ValueError(f"requests[{idx}] must be an object")
                    msgs = normalize_messages(sub.get("messages"))
                    sub_max = sub.get("max_completion_tokens", sub.get("max_tokens", default_batch_max))
                    if sub_max is None:
                        sub_max = default_batch_max
                    sub_max = int(sub_max)
                    if sub_max <= 0:
                        raise ValueError(f"requests[{idx}].max_tokens must be positive")
                    sub_max = min(sub_max, spec["default_max_tokens"])
                    sub_stops = parse_stops(sub.get("stop", req.get("stop")))
                    batch_items.append({"messages": msgs, "max_tokens": sub_max, "stops": sub_stops})
            except (ValueError, TypeError) as exc:
                self.send_json(HTTPStatus.BAD_REQUEST, {"error": {"message": str(exc), "type": "invalid_request_error"}})
                return

            try:
                result = registry.run_batch(
                    spec["id"],
                    batch_items,
                    temperature=temperature,
                    top_p=top_p,
                    completion_batch_size=completion_batch_size,
                    prefill_batch_size=prefill_batch_size,
                )
            except ValueError as exc:
                self.send_json(HTTPStatus.BAD_REQUEST, {"error": {"message": str(exc), "type": "invalid_request_error"}})
                return
            except Exception as exc:
                self.send_json(HTTPStatus.INTERNAL_SERVER_ERROR, {"error": {"message": str(exc), "type": "server_error"}})
                return

            self.send_json(HTTPStatus.OK, result)

        def _proxy_to_worker(self, worker, path, raw_body):
            try:
                worker.ensure_started()
            except Exception as exc:
                self.send_json(HTTPStatus.SERVICE_UNAVAILABLE, {"error": {"message": str(exc), "type": "server_error"}})
                return
            conn = None
            try:
                conn = http.client.HTTPConnection("127.0.0.1", worker.port, timeout=600)
                conn.request("POST", path, body=raw_body, headers={"Content-Type": "application/json", "Content-Length": str(len(raw_body))})
                resp = conn.getresponse()
                ctype = resp.getheader("Content-Type", "application/json")
                self.send_response(resp.status)
                self.send_header("Content-Type", ctype)
                clen = resp.getheader("Content-Length")
                if clen is not None:
                    self.send_header("Content-Length", clen)
                if "text/event-stream" in ctype:
                    self.send_header("Cache-Control", "no-cache")
                self.send_header("Connection", "close")
                self.end_headers()
                if "text/event-stream" in ctype:
                    while True:
                        line = resp.readline()
                        if not line:
                            break
                        self.wfile.write(line)
                        if line == b"\n":
                            self.wfile.flush()
                    self.wfile.flush()
                else:
                    body = resp.read()
                    self.wfile.write(body)
                    self.wfile.flush()
            except BrokenPipeError:
                return
            except Exception as exc:
                self.send_json(HTTPStatus.BAD_GATEWAY, {"error": {"message": f"worker proxy error: {exc}", "type": "server_error"}})
            finally:
                if conn is not None:
                    try:
                        conn.close()
                    except Exception:
                        pass

        def do_POST(self):
            path = self.path.split("?", 1)[0]
            if path not in ("/v1/chat/completions", "/v1/chat/completions/batch"):
                self.send_json(HTTPStatus.NOT_FOUND, {"error": {"message": f"unknown path: {path}", "type": "invalid_request_error"}})
                return

            try:
                content_length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                self.send_json(HTTPStatus.BAD_REQUEST, {"error": {"message": "invalid Content-Length", "type": "invalid_request_error"}})
                return
            if content_length <= 0 or content_length > MAX_BODY_BYTES:
                self.send_json(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, {"error": {"message": "request body empty or exceeds 2 MiB", "type": "invalid_request_error"}})
                return

            raw = self.rfile.read(content_length)
            try:
                req = json.loads(raw.decode("utf-8"))
                if not isinstance(req, dict):
                    raise ValueError("JSON body must be an object")
            except (UnicodeDecodeError, json.JSONDecodeError, ValueError) as exc:
                self.send_json(HTTPStatus.BAD_REQUEST, {"error": {"message": str(exc), "type": "invalid_request_error"}})
                return

            resolved_id = registry.resolve_id(req.get("model"))
            worker = registry.get_worker(resolved_id)
            if worker is not None:
                self._proxy_to_worker(worker, path, raw)
                return

            if path == "/v1/chat/completions/batch":
                self._handle_batch(req)
                return

            spec = registry.get_spec(resolved_id)
            try:
                messages = normalize_messages(req.get("messages"))
                raw_max = req.get("max_completion_tokens", req.get("max_tokens", spec["default_max_tokens"]))
                if raw_max is None:
                    raw_max = spec["default_max_tokens"]
                max_tokens = int(raw_max)
                if max_tokens <= 0:
                    raise ValueError("max_tokens must be positive")
                max_tokens = min(max_tokens, spec["default_max_tokens"])
                temperature = float(req.get("temperature", 0.0) or 0.0)
                if temperature < 0.0:
                    raise ValueError("temperature must be non-negative")
                top_p = float(req.get("top_p", 1.0) if req.get("top_p") is not None else 1.0)
                stops = parse_stops(req.get("stop"))
                stream = bool(req.get("stream", False))
                stream_options = req.get("stream_options") or {}
                include_usage = bool(isinstance(stream_options, dict) and stream_options.get("include_usage"))
            except (ValueError, TypeError) as exc:
                self.send_json(HTTPStatus.BAD_REQUEST, {"error": {"message": str(exc), "type": "invalid_request_error"}})
                return

            completion_id = f"chatcmpl-{uuid.uuid4().hex}"
            created = int(time.time())

            if not stream:
                try:
                    engine, result = registry.run_generate(spec["id"], messages, max_tokens, temperature, top_p, stops)
                except ValueError as exc:
                    self.send_json(HTTPStatus.BAD_REQUEST, {"error": {"message": str(exc), "type": "invalid_request_error"}})
                    return
                except Exception as exc:
                    self.send_json(HTTPStatus.INTERNAL_SERVER_ERROR, {"error": {"message": str(exc), "type": "server_error"}})
                    return

                self.send_json(
                    HTTPStatus.OK,
                    {
                        "id": completion_id,
                        "object": "chat.completion",
                        "created": created,
                        "model": engine.model_id,
                        "choices": [
                            {
                                "index": 0,
                                "message": {
                                    "role": "assistant",
                                    "content": result["content"],
                                },
                                "finish_reason": result["finish_reason"],
                            }
                        ],
                        "usage": {
                            "prompt_tokens": result["prompt_tokens"],
                            "completion_tokens": result["completion_tokens"],
                            "total_tokens": result["prompt_tokens"] + result["completion_tokens"],
                        },
                    },
                )
                registry.schedule_disk_save(engine, result.get("pending_disk_save"))
                return

            # Stream unchunked SSE (Connection: close, no Transfer-Encoding: chunked)
            # writing each complete event in a single write+flush for Mesh-LLM 0.72.2.
            self.send_response(HTTPStatus.OK)
            self.send_header("Content-Type", "text/event-stream; charset=utf-8")
            self.send_header("Cache-Control", "no-cache")
            self.send_header("Connection", "close")
            self.end_headers()

            def send_sse(obj):
                frame = f"data: {json.dumps(obj, ensure_ascii=False, allow_nan=False)}\n\n".encode("utf-8")
                self.wfile.write(frame)
                self.wfile.flush()

            try:
                send_sse(
                    {
                        "id": completion_id,
                        "object": "chat.completion.chunk",
                        "created": created,
                        "model": spec["id"],
                        "choices": [{"index": 0, "delta": {"role": "assistant", "content": ""}, "finish_reason": None}],
                    }
                )

                def on_delta(piece):
                    send_sse(
                        {
                            "id": completion_id,
                            "object": "chat.completion.chunk",
                            "created": created,
                            "model": spec["id"],
                            "choices": [{"index": 0, "delta": {"content": piece}, "finish_reason": None}],
                        }
                    )

                engine, result = registry.run_generate(
                    spec["id"], messages, max_tokens, temperature, top_p, stops, on_delta=on_delta
                )
                send_sse(
                    {
                        "id": completion_id,
                        "object": "chat.completion.chunk",
                        "created": created,
                        "model": engine.model_id,
                        "choices": [{"index": 0, "delta": {}, "finish_reason": result["finish_reason"]}],
                    }
                )
                if include_usage:
                    send_sse(
                        {
                            "id": completion_id,
                            "object": "chat.completion.chunk",
                            "created": created,
                            "model": engine.model_id,
                            "choices": [],
                            "usage": {
                                "prompt_tokens": result["prompt_tokens"],
                                "completion_tokens": result["completion_tokens"],
                                "total_tokens": result["prompt_tokens"] + result["completion_tokens"],
                            },
                        }
                    )
                self.wfile.write(b"data: [DONE]\n\n")
                self.wfile.flush()
                registry.schedule_disk_save(engine, result.get("pending_disk_save"))
            except BrokenPipeError:
                return
            except Exception as exc:
                try:
                    send_sse({"error": {"message": str(exc), "type": "server_error"}})
                    self.wfile.write(b"data: [DONE]\n\n")
                    self.wfile.flush()
                except BrokenPipeError:
                    return

    return OpenAIHandler


def main():
    parser = argparse.ArgumentParser(prog="mac-pro-mlx-serve", description=__doc__)
    parser.add_argument("--vendor-site", type=Path, required=True)
    parser.add_argument("--model-dir", type=Path, default=None)
    parser.add_argument("--model-id", default=None)
    parser.add_argument("--host", default=os.environ.get("MLX_SERVE_HOST", "127.0.0.1"))
    parser.add_argument("--port", type=int, default=int(os.environ.get("MLX_SERVE_PORT", "13305")))
    parser.add_argument("--max-context", type=int, default=int(os.environ.get("MLX_SERVE_MAX_CONTEXT", "16384")))
    parser.add_argument("--max-tokens", type=int, default=int(os.environ.get("MLX_SERVE_MAX_TOKENS", "2048")))
    parser.add_argument("--kv-cache-dir", type=Path, default=None)
    parser.add_argument("--models-config", type=Path, default=None)
    parser.add_argument("--worker", action="store_true", help="Run as an isolated single-model worker subprocess")
    args = parser.parse_args()

    if os.geteuid() == 0:
        parser.error("run as an unprivileged GPU caller")

    model_dir_str = os.environ.get("MLX_SERVE_MODEL_DIR") or (str(args.model_dir) if args.model_dir else "")
    if not model_dir_str:
        parser.error("specify --model-dir or MLX_SERVE_MODEL_DIR")
    model_dir = Path(model_dir_str).resolve(strict=True)
    model_id = os.environ.get("MLX_SERVE_MODEL_ID") or args.model_id or "mac-pro/qwen3-4b-4bit"

    os.environ.update(
        HF_HUB_OFFLINE="1",
        TRANSFORMERS_OFFLINE="1",
        HF_HUB_DISABLE_TELEMETRY="1",
        TOKENIZERS_PARALLELISM="false",
        OPENBLAS_NUM_THREADS="1",
        OMP_NUM_THREADS="1",
    )

    vendor = args.vendor_site.resolve(strict=True)
    sys.path.insert(0, str(vendor))

    kv_cache_dir_str = os.environ.get("MLX_SERVE_KV_CACHE_DIR") or (str(args.kv_cache_dir) if args.kv_cache_dir else "")
    actor = GpuActor()

    def _init_on_actor():
        mx, gpu_info, dispatches = physical_gpu()
        lm = importlib.import_module("mlx_lm")
        if lm.__version__ != LM_VERSION:
            raise RuntimeError(f"expected mlx-lm {LM_VERSION}, got {lm.__version__}")
        generate_mod = importlib.import_module("mlx_lm.generate")
        cache_mod = importlib.import_module("mlx_lm.models.cache")
        sample_mod = importlib.import_module("mlx_lm.sample_utils")
        install_m2_ultra_fast_paths(mx, generate_mod)

        t0 = time.monotonic()
        model, tokenizer = lm.load(model_dir, lazy=False)
        sys.stderr.write(
            f"[mac-pro-mlx-serve] loaded {model_id} from {model_dir} on {gpu_info.get('device_name')} in {time.monotonic() - t0:.2f}s\n"
        )
        sys.stderr.flush()

        default_engine = MLXEngine(
            mx=mx,
            gpu_info=gpu_info,
            dispatches=dispatches,
            model=model,
            tokenizer=tokenizer,
            generate_mod=generate_mod,
            cache_mod=cache_mod,
            sample_mod=sample_mod,
            model_id=model_id,
            max_context=args.max_context,
            default_max_tokens=args.max_tokens,
            kv_cache_dir=kv_cache_dir_str or None,
        )
        return ModelRegistry(
            actor=actor,
            mx=mx,
            gpu_info=gpu_info,
            dispatches=dispatches,
            lm_mod=lm,
            generate_mod=generate_mod,
            cache_mod=cache_mod,
            sample_mod=sample_mod,
            kv_cache_dir=kv_cache_dir_str or None,
            default_engine=default_engine,
            vendor_site=vendor,
            base_port=args.port,
        )

    registry = actor.run(_init_on_actor)

    if not args.worker:
        models_cfg_str = os.environ.get("MLX_SERVE_MODELS_CONFIG") or (str(args.models_config) if args.models_config else "")
        if models_cfg_str:
            registry.register_from_config(Path(models_cfg_str))
        atexit.register(registry.stop_all_workers)

    server = FastThreadingHTTPServer((args.host, args.port), make_handler(registry))

    def shutdown_handler(_signum, _frame):
        registry.stop_all_workers()
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, shutdown_handler)
    signal.signal(signal.SIGINT, shutdown_handler)

    sys.stderr.write(f"[mac-pro-mlx-serve] listening on http://{args.host}:{args.port}\n")
    sys.stderr.flush()
    server.serve_forever()


if __name__ == "__main__":
    main()
