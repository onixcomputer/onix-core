#!/usr/bin/env python3
"""Download a HuggingFace mlx-community checkpoint in parallel and register it
in /var/lib/mac-pro-mlx-serve/models.json for multi-model serving on britton-mac-pro.
"""

import argparse
import concurrent.futures
import json
import os
import time
import urllib.request
from pathlib import Path


def download_repo(repo: str, dst: Path, workers: int = 4) -> int:
    dst.mkdir(parents=True, exist_ok=True)
    with urllib.request.urlopen(f"https://huggingface.co/api/models/{repo}?blobs=true", timeout=30) as r:
        meta = json.loads(r.read())
    files = [s for s in meta["siblings"] if not s["rfilename"].startswith(".")]

    def fetch_one(s):
        fn = s["rfilename"]
        expected = s.get("size")
        out = dst / fn
        out.parent.mkdir(parents=True, exist_ok=True)
        if out.exists() and expected and out.stat().st_size == expected:
            return fn, expected, True
        url = f"https://huggingface.co/{repo}/resolve/main/{fn}"
        tmp = dst / f".tmp-{fn.replace('/', '_')}"
        got = 0
        with urllib.request.urlopen(url, timeout=900) as resp, open(tmp, "wb") as f:
            while True:
                buf = resp.read(8 * 1024 * 1024)
                if not buf:
                    break
                f.write(buf)
                got += len(buf)
        if expected and got != expected:
            raise RuntimeError(f"size mismatch for {fn}: got {got} expected {expected}")
        os.replace(tmp, out)
        return fn, got, False

    total = 0
    t0 = time.monotonic()
    with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as ex:
        for fn, sz, cached in ex.map(fetch_one, files):
            total += sz
            tag = "CACHED" if cached else "OK"
            print(f"  [{tag}] {fn} ({sz / 1024**2:.1f} MiB)", flush=True)
    dt = time.monotonic() - t0
    print(f"Downloaded {repo}: {total / 1024**3:.2f} GiB in {dt:.1f}s ({total / 1024**2 / max(dt, 0.01):.1f} MiB/s)")
    return total


def register_model(
    config_path: Path,
    model_id: str,
    model_dir: Path,
    preload: bool,
    max_context: int,
    default_max_tokens: int,
) -> None:
    if config_path.is_file():
        cfg = json.loads(config_path.read_text(encoding="utf-8"))
    else:
        cfg = {"models": []}
    models = [m for m in cfg.get("models", []) if m.get("id") != model_id]
    entry = {
        "id": model_id,
        "path": str(model_dir),
        "preload": preload,
        "max_context": max_context,
        "default_max_tokens": default_max_tokens,
    }
    cfg_file = model_dir / "config.json"
    if cfg_file.is_file():
        try:
            mcfg = json.loads(cfg_file.read_text(encoding="utf-8"))
            if mcfg.get("model_type") == "qwen3_moe":
                entry["env"] = {"MLX_OMARCHY_FOLD": "0"}
        except Exception:
            pass
    models.append(entry)
    cfg["models"] = models
    tmp = config_path.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(cfg, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, config_path)
    print(f"Registered {model_id} -> {model_dir} in {config_path}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("repo", help="HuggingFace repo id, e.g. mlx-community/Qwen3.6-35B-A3B-4bit")
    parser.add_argument("--id", required=True, help="Served OpenAI model id, e.g. mac-pro/qwen3.6-35b-a3b-4bit")
    parser.add_argument("--models-root", type=Path, default=Path("/var/lib/mac-pro-mlx-serve/models"))
    parser.add_argument("--config", type=Path, default=Path("/var/lib/mac-pro-mlx-serve/models.json"))
    parser.add_argument("--preload", action="store_true", help="Preload model asynchronously at service start")
    parser.add_argument("--max-context", type=int, default=32768)
    parser.add_argument("--max-tokens", type=int, default=4096)
    parser.add_argument("--workers", type=int, default=4)
    args = parser.parse_args()

    slug = args.id.split("/")[-1]
    model_dir = args.models_root / slug
    download_repo(args.repo, model_dir, workers=args.workers)
    register_model(args.config, args.id, model_dir, args.preload, args.max_context, args.max_tokens)


if __name__ == "__main__":
    main()
