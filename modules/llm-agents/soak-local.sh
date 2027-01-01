#!/usr/bin/env bash
# Non-root local soak installer for britton-desktop before `onix-deploy`.
#
# Installs and verifies:
#   1. Multi-repo Mneme session scopes (0600) for mnemed, agy, and omp
#   2. User systemd unit `mnemed.service` (Unix socket `$XDG_RUNTIME_DIR/mneme/mnemed.sock`)
#   3. Full `omp` MCP parity (`mneme`, `vein` w/ fleet index env, `octet`, `valence`, `lattice`, `noble`, `wiki`)
#      + `wiki` MCP in `agy`
#   4. Native `omp` `onix-stack` extension under `~/.omp/agent/extensions/onix-stack`
#   5. Rust `onix-agent-hook` binary + `agy` `hooks.json` upgrade (when binary is built)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
ENFORCEMENT="${ONIX_STACK_ENFORCEMENT:-hybrid}"
AUTO_REWRITE="${ONIX_AUTO_REWRITE:-0}"

log() { printf '[soak-local] %s\n' "$*"; }

# 1. Build Rust `onix-agent-hook` if complete (all shell sources present).
HOOK_BIN="${XDG_STATE_HOME:-$HOME/.local/state}/onix-soak/bin/onix-agent-hook"
HOOK_SRC="$REPO_ROOT/pkgs/onix-agent-hook"
if [ -f "$HOOK_SRC/src/bin/onix-agent-hook.rs" ]; then
  log "Building pkgs/onix-agent-hook (release, zero external crates)..."
  HOOK_TARGET="${CARGO_TARGET_DIR:-$HOME/.cargo-target}"
  (cd "$HOOK_SRC" && CARGO_TARGET_DIR="$HOOK_TARGET" cargo build --release --offline && CARGO_TARGET_DIR="$HOOK_TARGET" cargo test --all-targets --offline)
  mkdir -p "$(dirname "$HOOK_BIN")"
  install -m 0755 "$HOOK_TARGET/release/onix-agent-hook" "$HOOK_BIN.tmp.$$"
  mv -f "$HOOK_BIN.tmp.$$" "$HOOK_BIN"
  "$HOOK_BIN" --self-test
else
  log "Note: $HOOK_SRC/src/bin/onix-agent-hook.rs not yet present; skipping Rust hook build."
fi

# 2. Reconcile Mneme session scopes (0600) across OnixResearch + existing repos.
if [ -x "$HOOK_BIN" ]; then
  log "Syncing Mneme scopes via onix-agent-hook sync-scopes..."
  "$HOOK_BIN" sync-scopes
else
  log "Syncing Mneme scopes via python3 fallback..."
  python3 - <<'PY'
import json, os, tempfile
from pathlib import Path

home = Path.home()
cfg_dir = home / ".config" / "mneme"
cfg_dir.mkdir(parents=True, exist_ok=True)
os.chmod(cfg_dir, 0o700)

scopes = {
    "user:britton-desktop",
    "project:onixresearch",
    "project:workday-rs",
    "project:workday-dev",
    "project:ksi",
    "project:onix-core",
}

agy_path = cfg_dir / "antigravity-session.json"
ws_root = str(home / ".local" / "share" / "mneme" / "britton-desktop")
if agy_path.is_file() and not agy_path.is_symlink():
    try:
        old = json.loads(agy_path.read_text(encoding="utf-8"))
        ws_root = old.get("workspace_root", ws_root)
        for s in old.get("scopes", []):
            if isinstance(s, str) and s.split(":", 1)[0] in ("user", "project", "team", "shared", "session"):
                scopes.add(s)
    except Exception:
        pass

onix_root = home / "git" / "OnixResearch"
if onix_root.is_dir():
    for child in onix_root.iterdir():
        if not child.is_dir():
            continue
        name = child.name
        if (
            name.startswith(".")
            or name in ("archive", "generated", "public", "result")
            or name.endswith("-worktrees")
            or "-2026" in name
            or "-anonymous-acquisition-" in name
        ):
            continue
        if (child / ".git").exists() or (child / "Cargo.toml").exists() or (child / "flake.nix").exists():
            scopes.add(f"project:{name.lower()}")

sorted_scopes = sorted(scopes)
for principal, fname in [
    ("mnemed-britton-desktop", "mnemed-session.json"),
    ("antigravity-britton-desktop", "antigravity-session.json"),
    ("omp-britton-desktop", "omp-session.json"),
]:
    target = cfg_dir / fname
    if target.is_symlink():
        continue
    doc = {"principal": principal, "workspace_root": ws_root, "scopes": sorted_scopes}
    fd, tmp = tempfile.mkstemp(prefix=f".{fname}.", dir=cfg_dir)
    os.fchmod(fd, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(doc, fh, indent=2)
        fh.write("\n")
    os.replace(tmp, target)
print(json.dumps({"scope_count": len(sorted_scopes), "workspace_root": ws_root}))
PY
fi

# 3. Install & start user systemd service `mnemed.service`.
UNIT_DIR="$HOME/.config/systemd/user"
mkdir -p "$UNIT_DIR" "$HOME/.cache/mneme"
UNIT_FILE="$UNIT_DIR/mnemed.service"
if [ -L "$UNIT_FILE" ]; then
  log "Preserving home-manager-managed $UNIT_FILE"
else
  cat >"$UNIT_FILE.tmp.$$" <<EOF
[Unit]
Description=Mneme Persistent Multi-Client Epistemic Memory Daemon (mnemed)
After=default.target

[Service]
Type=simple
ExecStart=$HOME/.local/bin/mneme daemon serve --session $HOME/.config/mneme/mnemed-session.json --socket %t/mneme/mnemed.sock --trace-log $HOME/.cache/mneme/mcp-trace.jsonl --trace-harness mnemed
Restart=on-failure
RestartSec=2

[Install]
WantedBy=default.target
EOF
  mv -f "$UNIT_FILE.tmp.$$" "$UNIT_FILE"
fi
systemctl --user daemon-reload
systemctl --user enable --now mnemed.service
sleep 0.5
"$HOME/.local/bin/mneme" daemon status --socket "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/mneme/mnemed.sock" || true

# 4. Install native `omp` `onix-stack` extension locally (soak directory).
OMP_EXT_DIR="$HOME/.omp/agent/extensions/onix-stack"
if [ -L "$OMP_EXT_DIR" ]; then
  rm -f "$OMP_EXT_DIR"
fi
mkdir -p "$OMP_EXT_DIR"
cp "$SCRIPT_DIR/onix-stack/index.ts" "$OMP_EXT_DIR/index.ts"
cp "$SCRIPT_DIR/onix-stack/core.ts" "$OMP_EXT_DIR/core.ts"
cp "$SCRIPT_DIR/onix-stack/compaction.ts" "$OMP_EXT_DIR/compaction.ts"
cp "$SCRIPT_DIR/onix-stack/sockets.ts" "$OMP_EXT_DIR/sockets.ts"
log "Installed omp extension to $OMP_EXT_DIR"

# 5. Merge full OnixResearch MCP parity into `~/.omp/agent/mcp.json` and `wiki` into `~/.gemini/config/mcp_config.json`.
merge_mcp_file() {
  local file="$1"
  local mode="$2"
  local dir
  dir="$(dirname "$file")"
  mkdir -p "$dir"
  [ -L "$file" ] && {
    log "Skipping symlink $file"
    return 0
  }
  local current="{}"
  [ -s "$file" ] && current="$(cat "$file")"
  local updated
  if [ "$mode" = "omp" ]; then
    updated="$(printf '%s\n' "$current" | jq --arg home "$HOME" '
      .mcpServers = (.mcpServers // {})
      | .mcpServers.mneme = (.mcpServers.mneme // {
          command: ($home + "/.local/bin/mneme"),
          args: ["agent", "mcp", "--session", ($home + "/.config/mneme/omp-session.json"), "--trace-harness", "omp"]
        })
      | .mcpServers.vein = {
          command: ($home + "/.local/bin/vein"),
          args: ["mcp"],
          env: {
            VEIN_FLEET_INDEX: ($home + "/.cache/vein/onixresearch-fleet-index.json"),
            KAMACITE_DOMAIN_TYPES_RECEIPT: ($home + "/.cache/vein/fleet-domain-types-receipt.json"),
            MNEME_PLAYBOOK_PATH: ($home + "/.cache/vein/mneme-playbook-store.json"),
            VEIN_VALENCE_CACHE: ($home + "/.cache/vein/valence-proof-cache.json")
          }
        }
      | .mcpServers.octet = (.mcpServers.octet // {
          command: ($home + "/.local/bin/cargo-octet"),
          args: ["mcp"],
          env: {
            OCTET_KAMACITE_RECEIPT: ($home + "/.cache/vein/fleet-domain-types-receipt.json"),
            OCTET_QUANTITY_RECEIPT: ($home + "/.cache/vein/fleet-quantities-receipt.json")
          }
        })
      | .mcpServers.valence = (.mcpServers.valence // {
          command: ($home + "/.local/bin/valence"),
          args: ["mcp", "--store", ($home + "/.cache/vein/valence-proof-cache")]
        })
      | .mcpServers.lattice = (.mcpServers.lattice // {
          command: ($home + "/.local/bin/lattice"),
          args: ["mcp", "--root", ($home + "/git/OnixResearch")]
        })
      | .mcpServers.noble = (.mcpServers.noble // {
          command: ($home + "/.local/bin/noble-tools"),
          args: ["mcp-server"]
        })
      | .mcpServers.wiki = (.mcpServers.wiki // {
          command: ($home + "/git/OnixResearch/wiki/integrations/pi/launch.sh"),
          args: []
        })
    ')"
  else
    updated="$(printf '%s\n' "$current" | jq --arg home "$HOME" '
      .mcpServers = (.mcpServers // {})
      | .mcpServers.wiki = (.mcpServers.wiki // {
          command: ($home + "/git/OnixResearch/wiki/integrations/pi/launch.sh"),
          args: []
        })
    ')"
  fi
  local tmp
  tmp="$(mktemp "$dir/.mcp.json.XXXXXX")"
  chmod 0600 "$tmp"
  printf '%s\n' "$updated" >"$tmp"
  mv -f "$tmp" "$file"
  log "Updated $file ($mode parity)"
}

merge_mcp_file "$HOME/.omp/agent/mcp.json" "omp"
merge_mcp_file "$HOME/.gemini/config/mcp_config.json" "agy"

# 6. Upgrade `~/.gemini/config/hooks.json` when `onix-agent-hook` is built.
if [ -x "$HOOK_BIN" ]; then
  HOOKS_FILE="$HOME/.gemini/config/hooks.json"
  if [ ! -L "$HOOKS_FILE" ] && [ -s "$HOOKS_FILE" ]; then
    tmp="$(mktemp "$(dirname "$HOOKS_FILE")/.hooks.json.XXXXXX")"
    chmod 0600 "$tmp"
    jq --arg hook "$HOOK_BIN" --arg enf "$ENFORCEMENT" --arg rw "$AUTO_REWRITE" '
      del(.["mneme-session-brief"], .["vein-shift-left"])
      | .["onix-stack"] = {
          SessionStart: [{type: "command", command: ("ONIX_STACK_ENFORCEMENT=" + $enf + " " + $hook + " --antigravity SessionStart"), timeout: 5}],
          PreInvocation: [{type: "command", command: ("ONIX_STACK_ENFORCEMENT=" + $enf + " " + $hook + " --antigravity PreInvocation"), timeout: 5}],
          PreToolUse: [{matcher: "edit_file|write_file|run_command|invoke_subagent|swarm", hooks: [{type: "command", command: ("ONIX_STACK_ENFORCEMENT=" + $enf + " ONIX_AUTO_REWRITE=" + $rw + " " + $hook + " --antigravity PreToolUse"), timeout: 5}]}],
          PostToolUse: [{matcher: "edit_file|write_file|run_command", hooks: [{type: "command", command: ("ONIX_STACK_ENFORCEMENT=" + $enf + " " + $hook + " --antigravity PostToolUse"), timeout: 5}]}],
          Stop: [{type: "command", command: ("ONIX_STACK_ENFORCEMENT=" + $enf + " " + $hook + " --antigravity Stop"), timeout: 8}]
        }
    ' "$HOOKS_FILE" >"$tmp"
    mv -f "$tmp" "$HOOKS_FILE"
    log "Upgraded $HOOKS_FILE to unified Rust onix-agent-hook"
  fi
  "$HOOK_BIN" status
fi
log "Local soak bootstrap complete."
