#!/usr/bin/env bash
# Import one speculative Lattice workflow into its own Lattice store and run it
# headlessly. This is the single adapter between systemd and Lattice; the
# stages themselves are the workflow's nodes.
set -euo pipefail
umask 077

usage() {
  cat <<'EOF'
usage: speculative-coexec-run --workflow FILE --config FILE

Environment: SPECULATIVE_LATTICE (Lattice executable, default: lattice on PATH).
EOF
}

workflow=""
config=""
lattice="${SPECULATIVE_LATTICE:-lattice}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --workflow) workflow="$2"; shift 2 ;;
    --config) config="$2"; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    *) echo "speculative-coexec-run: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [ -z "$workflow" ] || [ -z "$config" ]; then
  usage >&2
  exit 2
fi

if [[ "$lattice" == */* ]]; then
  if [ ! -x "$lattice" ]; then
    echo "speculative-coexec-run: [skip] Lattice executable $lattice not found or not executable" >&2
    exit 0
  fi
elif ! command -v "$lattice" >/dev/null 2>&1; then
  echo "speculative-coexec-run: [skip] Lattice executable $lattice not found on PATH" >&2
  exit 0
fi

# Headless shell nodes need run-scoped local-effect authority, which Lattice
# grants only through `run --allow-local-effects` (OnixResearch/lattice
# d41d2f54, 2026-12-02). Older builds fail every shell node, so skip cleanly
# instead of failing periodic systemd timer runs.
if ! "$lattice" run --help 2>/dev/null | grep -q -- '--allow-local-effects'; then
  echo "speculative-coexec-run: [skip] $lattice predates run --allow-local-effects; skipping headless run" >&2
  exit 0
fi

name="$(basename "$workflow" .ncl)"
"$lattice" --config "$config" import --check "$workflow" >&2
"$lattice" --config "$config" import "$workflow" >&2
summary="$("$lattice" --config "$config" run --allow-local-effects --output json "$name")"
printf '%s\n' "$summary"
status="$(printf '%s' "$summary" | jq -r '.status')"
if [ "$status" != succeeded ]; then
  run_id="$(printf '%s' "$summary" | jq -r '.run_id')"
  "$lattice" --config "$config" runs show "$run_id" >&2 || true
  echo "speculative-coexec-run: $name run $run_id ended $status" >&2
  exit 1
fi
