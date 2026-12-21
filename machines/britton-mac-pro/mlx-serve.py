#!/usr/bin/env python3
"""Loopback OpenAI-compatible HTTP server for pinned mlx-fast on M2 Ultra."""

import argparse
import ctypes
import importlib
import importlib.metadata
import json
import os
import signal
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
CHUNK = 512
PREFILL_STEP_SIZE = int(os.environ.get("MLX_SERVE_PREFILL_STEP_SIZE", "2048"))
MAX_BODY_BYTES = 2 * 1024 * 1024
MAX_KV_BYTES = int(os.environ.get("MLX_SERVE_MAX_KV_BYTES", str(16 * 1024**3)))
MAX_KV_ENTRIES = int(os.environ.get("MLX_SERVE_MAX_KV_ENTRIES", "8"))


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
    def __init__(self, mx, gpu_info, dispatches, model, tokenizer, generate_mod, cache_mod, sample_mod, model_id, max_context, default_max_tokens):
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
        self.lock = threading.Lock()
        self.saved = []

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

        with self.lock:
            reused, match = 0, None
            for i, entry in enumerate(self.saved):
                length = match_length(prompt, entry[0])
                if length and length >= reused:
                    reused, match = length, i

            if match is not None:
                saved_ids, layers, _ = self.saved.pop(match)
                trim_to(self.cache_mod, layers, len(saved_ids), reused)
            else:
                layers = self.cache_mod.make_prompt_cache(self.model)

            trace_before = self.dispatches()
            ids = []
            detok = self.tokenizer.detokenizer
            detok.reset()
            emitted_text = ""
            pending_text = ""
            finish_reason = "length"
            max_stop_len = max((len(s) for s in stops), default=0)

            steps = self.generate_mod.generate_step(
                self.mx.array(prompt[reused:], dtype=self.mx.int32),
                self.model,
                max_tokens=effective_max,
                sampler=sampler,
                prefill_step_size=PREFILL_STEP_SIZE,
                prompt_cache=layers,
            )
            try:
                for token, _ in steps:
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
            if layers is not None and keep >= CHUNK:
                try:
                    trim_to(self.cache_mod, layers, len(prompt) + len(ids), keep)
                    allocated = sum(layer.nbytes for layer in layers)
                    if allocated <= MAX_KV_BYTES:
                        kv_bytes = sum(entry[2] for entry in self.saved)
                        while len(self.saved) >= MAX_KV_ENTRIES or kv_bytes + allocated > MAX_KV_BYTES:
                            kv_bytes -= self.saved.pop(0)[2]
                        self.saved.append((tuple(prompt[:keep]), layers, allocated))
                except Exception:
                    pass

            return {
                "content": emitted_text,
                "finish_reason": finish_reason,
                "prompt_tokens": len(prompt),
                "completion_tokens": len(ids),
                "reused_tokens": reused,
                "vulkan_dispatches": vk_dispatches,
            }


def make_handler(engine):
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
                self.send_json(
                    HTTPStatus.OK,
                    {
                        "status": "ok",
                        "model": engine.model_id,
                        "device": engine.gpu_info.get("device_name", "unknown"),
                        "driver": engine.gpu_info.get("driver", "unknown"),
                        "mlx_version": MLX_VERSION,
                        "kv_entries": len(engine.saved),
                        "kv_bytes": sum(entry[2] for entry in engine.saved),
                    },
                )
                return
            if path == "/v1/models":
                self.send_json(
                    HTTPStatus.OK,
                    {
                        "object": "list",
                        "data": [
                            {
                                "id": engine.model_id,
                                "object": "model",
                                "created": engine.created_ts,
                                "owned_by": "britton-mac-pro",
                            }
                        ],
                    },
                )
                return
            self.send_json(HTTPStatus.NOT_FOUND, {"error": {"message": f"unknown path: {path}", "type": "invalid_request_error"}})

        def do_POST(self):
            path = self.path.split("?", 1)[0]
            if path != "/v1/chat/completions":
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
                messages = normalize_messages(req.get("messages"))
                raw_max = req.get("max_completion_tokens", req.get("max_tokens", engine.default_max_tokens))
                if raw_max is None:
                    raw_max = engine.default_max_tokens
                max_tokens = int(raw_max)
                if max_tokens <= 0:
                    raise ValueError("max_tokens must be positive")
                max_tokens = min(max_tokens, engine.default_max_tokens)
                temperature = float(req.get("temperature", 0.0) or 0.0)
                if temperature < 0.0:
                    raise ValueError("temperature must be non-negative")
                top_p = float(req.get("top_p", 1.0) if req.get("top_p") is not None else 1.0)
                stops = parse_stops(req.get("stop"))
                stream = bool(req.get("stream", False))
                stream_options = req.get("stream_options") or {}
                include_usage = bool(isinstance(stream_options, dict) and stream_options.get("include_usage"))
            except (UnicodeDecodeError, json.JSONDecodeError, ValueError, TypeError) as exc:
                self.send_json(HTTPStatus.BAD_REQUEST, {"error": {"message": str(exc), "type": "invalid_request_error"}})
                return

            completion_id = f"chatcmpl-{uuid.uuid4().hex}"
            created = int(time.time())

            if not stream:
                try:
                    result = engine.generate(messages, max_tokens, temperature, top_p, stops)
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
                        "model": engine.model_id,
                        "choices": [{"index": 0, "delta": {"role": "assistant", "content": ""}, "finish_reason": None}],
                    }
                )

                def on_delta(piece):
                    send_sse(
                        {
                            "id": completion_id,
                            "object": "chat.completion.chunk",
                            "created": created,
                            "model": engine.model_id,
                            "choices": [{"index": 0, "delta": {"content": piece}, "finish_reason": None}],
                        }
                    )

                result = engine.generate(messages, max_tokens, temperature, top_p, stops, on_delta=on_delta)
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

    mx, gpu_info, dispatches = physical_gpu()
    lm = importlib.import_module("mlx_lm")
    if lm.__version__ != LM_VERSION:
        raise RuntimeError(f"expected mlx-lm {LM_VERSION}, got {lm.__version__}")
    generate_mod = importlib.import_module("mlx_lm.generate")
    cache_mod = importlib.import_module("mlx_lm.models.cache")
    sample_mod = importlib.import_module("mlx_lm.sample_utils")

    t0 = time.monotonic()
    model, tokenizer = lm.load(model_dir, lazy=False)
    sys.stderr.write(
        f"[mac-pro-mlx-serve] loaded {model_id} from {model_dir} on {gpu_info.get('device_name')} in {time.monotonic() - t0:.2f}s\n"
    )
    sys.stderr.flush()

    engine = MLXEngine(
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
    )

    server = ThreadingHTTPServer((args.host, args.port), make_handler(engine))

    def shutdown_handler(_signum, _frame):
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, shutdown_handler)
    signal.signal(signal.SIGINT, shutdown_handler)

    sys.stderr.write(f"[mac-pro-mlx-serve] listening on http://{args.host}:{args.port}\n")
    sys.stderr.flush()
    server.serve_forever()


if __name__ == "__main__":
    main()
