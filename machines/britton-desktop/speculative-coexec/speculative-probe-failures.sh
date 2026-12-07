#!/usr/bin/env bash
# Collect current breakage on this host as one JSON document on stdout:
# failed system (and, when reachable, user) units with their redacted, bounded
# journal tails, plus failing flake evaluation gates against a pinned Git
# revision (`git+file://<repo>?rev=<HEAD>`, never `path:`). Failures that
# already have a Decision Card or a terminal/active attempt record are skipped;
# transient-error attempts back off and retry once their retry window elapses.
# Exit status is 0 whether or not anything is broken; it is nonzero only when
# probing itself cannot run.
set -euo pipefail
umask 077

usage() {
  cat <<'EOF'
usage: speculative-probe-failures [--repo PATH] [--state-dir DIR] [--cards-dir DIR]
                                  [--eval-attr ATTR]... [--max-log-lines N]
                                  [--no-systemd] [--include-seen]

Environment defaults: SPECULATIVE_REPO, SPECULATIVE_STATE_DIR,
SPECULATIVE_CARDS_DIR, SPECULATIVE_EVAL_ATTRS (space-separated flake
attributes), SPECULATIVE_EVAL_TIMEOUT (seconds), SPECULATIVE_HOST.
EOF
}

state_root="${XDG_STATE_HOME:-$HOME/.local/state}"
repo="${SPECULATIVE_REPO:-$HOME/git/onix-core}"
state_dir="${SPECULATIVE_STATE_DIR:-$state_root/speculative-coexec}"
cards_dir="${SPECULATIVE_CARDS_DIR:-$state_root/onix-deck/cards}"
host="${SPECULATIVE_HOST:-$(uname -n)}"
eval_timeout="${SPECULATIVE_EVAL_TIMEOUT:-900}"
max_log_lines=40
max_log_bytes=16384
probe_systemd=1
include_seen=0
eval_attrs=()
if [ -n "${SPECULATIVE_EVAL_ATTRS:-}" ]; then
  read -r -a eval_attrs <<<"$SPECULATIVE_EVAL_ATTRS"
fi

while [ "$#" -gt 0 ]; do
  case "$1" in
    --repo) repo="$2"; shift 2 ;;
    --state-dir) state_dir="$2"; shift 2 ;;
    --cards-dir) cards_dir="$2"; shift 2 ;;
    --eval-attr) eval_attrs+=("$2"); shift 2 ;;
    --max-log-lines) max_log_lines="$2"; shift 2 ;;
    --no-systemd) probe_systemd=0; shift ;;
    --include-seen) include_seen=1; shift ;;
    -h | --help) usage; exit 0 ;;
    *) echo "speculative-probe-failures: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$max_log_lines" in
  '' | *[!0-9]*) echo "speculative-probe-failures: --max-log-lines must be a number" >&2; exit 2 ;;
esac

if command -v speculative-redact >/dev/null 2>&1; then
  redact_cmd=(speculative-redact --max-line-chars 512)
else
  redact_cmd=(bash "$(dirname "${BASH_SOURCE[0]}")/speculative-redact.sh" --max-line-chars 512)
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
records="$work/records.jsonl"
: >"$records"

fingerprint() {
  printf '%s' "$1" | sha256sum | cut -c1-64
}

# emit_record SOURCE SUBJECT SUMMARY FINGERPRINT_INPUT LOG_FILE
emit_record() {
  local fp
  fp="$(fingerprint "$4")"
  jq -cn \
    --arg source "$1" \
    --arg subject "$2" \
    --arg summary "$3" \
    --arg fingerprint "$fp" \
    --rawfile log "$5" \
    '{
      id: ("speculative-" + ($fingerprint | .[0:16])),
      fingerprint: $fingerprint,
      source: $source,
      subject: $subject,
      summary: $summary,
      log_tail: ($log | split("\n") | map(select(length > 0)))
    }' >>"$records"
}

# probe_units SCOPE_FLAG SOURCE_NAME
probe_units() {
  local scope="$1" source_name="$2" units_json unit invocation log_file
  if ! units_json="$(systemctl "$scope" list-units --state=failed --output=json --no-pager 2>/dev/null)"; then
    echo "speculative-probe-failures: systemctl $scope is unreachable; skipping $source_name" >&2
    return 0
  fi
  while IFS= read -r unit; do
    [ -n "$unit" ] || continue
    invocation="$(systemctl "$scope" show --property=InvocationID --value "$unit" 2>/dev/null || true)"
    log_file="$work/log-$source_name-$(fingerprint "$unit")"
    (journalctl "$scope" --unit="$unit" --lines="$max_log_lines" --no-pager --output=cat 2>/dev/null || true) \
      | head -c "$max_log_bytes" \
      | "${redact_cmd[@]}" \
      | tail -n "$max_log_lines" >"$log_file"
    emit_record "$source_name" "$unit" "$unit is in the failed state" "$source_name|$unit|$invocation" "$log_file"
  done < <(printf '%s' "$units_json" | jq -r '.[].unit')
}

if [ "$probe_systemd" -eq 1 ]; then
  probe_units --system systemd
  if [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -S "$XDG_RUNTIME_DIR/systemd/private" ]; then
    probe_units --user systemd-user
  fi
fi

repo_abs=""
repo_head=""
if [ -d "$repo" ]; then
  repo_abs="$(cd "$repo" && pwd -P)"
  if git -C "$repo_abs" rev-parse --verify HEAD >/dev/null 2>&1; then
    repo_head="$(git -C "$repo_abs" rev-parse HEAD)"
  fi
fi

if [ "${#eval_attrs[@]}" -gt 0 ]; then
  if [ -z "$repo_abs" ] || [ -z "$repo_head" ]; then
    echo "speculative-probe-failures: repository $repo is missing or has no HEAD commit" >&2
    exit 1
  fi
fi

for attr in "${eval_attrs[@]}"; do
  err_file="$work/eval-$(fingerprint "$attr")"
  flake="git+file://${repo_abs}?rev=${repo_head}"
  if timeout "$eval_timeout" nix eval --raw "$flake#$attr" >/dev/null 2>"$err_file"; then
    continue
  fi
  tail_file="$err_file.tail"
  # Drop evaluation warnings and their indented continuation lines; keep the
  # trace, whose `at <file>:<line>` lines locate the fault for diagnosis.
  awk '/^evaluation warning:/ { warning = 1; next }
       warning && /^                    / { next }
       { warning = 0; print }' "$err_file" \
    | tail -n "$max_log_lines" \
    | head -c "$max_log_bytes" \
    | "${redact_cmd[@]}" >"$tail_file"
  # Fingerprint the error statements, not the trace or the revision: trace
  # line numbers and HEAD move with unrelated commits, the statement does not.
  error_lines="$(grep -E '^[[:space:]]*error:' "$err_file" | sort -u || true)"
  emit_record nix-eval "$attr" "nix eval of $attr failed" "nix-eval|$attr|$error_lines" "$tail_file"
done

now_epoch="$(date +%s)"

seen() {
  local fp="$1" id="speculative-${1:0:16}" marker status retry_after
  if [ -e "$cards_dir/$id.json" ]; then
    return 0
  fi
  marker="$state_dir/attempts/$fp.json"
  if [ ! -f "$marker" ] || [ -L "$marker" ]; then
    return 1
  fi
  status="$(jq -r '.status // empty' "$marker" 2>/dev/null || true)"
  retry_after="$(jq -r '.retry_after_epoch // 0' "$marker" 2>/dev/null || echo 0)"
  case "$retry_after" in
    '' | *[!0-9]*) retry_after=0 ;;
  esac
  case "$status" in
    transient-error)
      [ "$now_epoch" -lt "$retry_after" ]
      ;;
    pending)
      if [ "$retry_after" -gt 0 ]; then
        [ "$now_epoch" -lt "$retry_after" ]
      else
        return 0
      fi
      ;;
    verified | rejected | applied)
      return 0
      ;;
    *)
      # Legacy attempt file without status: treat as seen.
      return 0
      ;;
  esac
}

fresh="$work/fresh.jsonl"
: >"$fresh"
skipped=0
while IFS= read -r record; do
  fp="$(printf '%s' "$record" | jq -r '.fingerprint')"
  if [ "$include_seen" -eq 0 ] && seen "$fp"; then
    skipped=$((skipped + 1))
    continue
  fi
  printf '%s\n' "$record" >>"$fresh"
done <"$records"

jq -cs \
  --arg host "$host" \
  --arg repo "${repo_abs:-$repo}" \
  --arg repo_head "$repo_head" \
  --arg probed_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --argjson skipped "$skipped" \
  '{
    schema_version: 1,
    kind: "speculative-probe",
    host: $host,
    repo: $repo,
    repo_head: (if $repo_head == "" then null else $repo_head end),
    base_rev: (if $repo_head == "" then null else $repo_head end),
    probed_at: $probed_at,
    has_failures: (length > 0),
    skipped_seen: $skipped,
    failure: (.[0] // null),
    failures: .
  }' "$fresh"
