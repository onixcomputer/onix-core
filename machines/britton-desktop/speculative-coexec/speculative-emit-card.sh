#!/usr/bin/env bash
# Turn a verified speculative-fix context into an onix-deck Decision Card at
# <cards-dir>/<id>.json and print the card on stdout. The card follows the
# shared schema_version 1 contract, records the pinned base_rev and
# patch_sha256, and points actions.approve_cmd at the trusted digest-pinned
# `speculative-apply-card` helper. Writes are atomic and keep private 0600
# permissions.
#
# --dry-run validates and prints the card without writing anything, so the
# stage runs standalone against a recorded context with no model or sandbox.
set -euo pipefail
umask 077

usage() {
  cat <<'EOF'
usage: speculative-emit-card [--dry-run] [--cards-dir DIR] [--input FILE]
                             [--project NAME] [--created-at RFC3339]

Reads the verify-stage context JSON from --input or stdin.
Environment: SPECULATIVE_CARDS_DIR, SPECULATIVE_REPO_SLUG.
EOF
}

state_root="${XDG_STATE_HOME:-$HOME/.local/state}"
cards_dir="${SPECULATIVE_CARDS_DIR:-$state_root/onix-deck/cards}"
project="${SPECULATIVE_REPO_SLUG:-onixcomputer/onix-core}"
created_at=""
input=""
dry_run=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) dry_run=1; shift ;;
    --cards-dir) cards_dir="$2"; shift 2 ;;
    --input) input="$2"; shift 2 ;;
    --project) project="$2"; shift 2 ;;
    --created-at) created_at="$2"; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    *) echo "speculative-emit-card: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

log() {
  echo "speculative-emit-card: $*" >&2
}

if [ -n "$input" ]; then
  context="$(cat "$input")"
else
  context="$(cat)"
fi
if [ -z "$created_at" ]; then
  created_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
fi

if ! card="$(printf '%s' "$context" | jq \
  --arg project "$project" --arg created_at "$created_at" '
  def required(path; name):
    path // error("context lacks " + name);
  (required(.failure.id; ".failure.id")) as $id
  | (required(.failure.subject; ".failure.subject")) as $subject
  | (required(.failure.source; ".failure.source")) as $source
  | (required(.verification.proof_status; ".verification.proof_status")) as $proof
  | (.diagnosis.patch_path // "") as $diff
  | (.verification.patch_sha256 // .diagnosis.patch_sha256 // "") as $patch_sha256
  | (.verification.base_rev // .sandbox.base_rev // .diagnosis.base_rev // .base_rev // .repo_head // "") as $base_rev
  | (.sandbox.path // "") as $worktree
  | ([.verification.checks[]? | select(.status == "passed") | .name]) as $passed
  | {
      schema_version: 1,
      id: $id,
      kind: "speculative-fix",
      title: (if $proof == "verified"
        then "\($subject) broke — fix verified, press a to approve"
        else "\($subject) broke — speculative fix \($proof)" end),
      summary: (
        [.failure.summary // "\($subject) failed"]
        + ((.diagnosis.explanation // "") | split("\n") | map(select(length > 0)) | .[0:4])
        + (if ($passed | length) > 0 then ["Passed: " + ($passed | join(", "))] else [] end)
        + (if .verification.reason then ["Not verified: " + .verification.reason] else [] end)
        + (if .diagnosis.backend then ["Diagnosed by \(.diagnosis.backend) (\(.diagnosis.model // "unknown model"))"] else [] end)
        + (if $base_rev != "" then ["Base revision: \($base_rev)"] else [] end)
        + (if $patch_sha256 != "" then ["Patch SHA-256: \($patch_sha256)"] else [] end)
        + (if .sandbox.kind then ["Sandbox: \(.sandbox.kind) at \(.sandbox.path)"] else [] end)
      ),
      severity: (if $proof != "verified" then "info"
        elif $source == "systemd" then "critical"
        else "warn" end),
      project: $project,
      created_at: $created_at,
      proof_status: $proof,
      base_rev: $base_rev,
      patch_sha256: $patch_sha256,
      diff_path: $diff,
      diff_sha256: (if $diff != "" and $patch_sha256 != "" then $patch_sha256 else "" end),
      worktree_path: $worktree,
      actions: {
        approve_cmd: (if $proof == "verified" and $base_rev != "" and $patch_sha256 != ""
          then [
            "speculative-apply-card",
            "--card-id", $id,
            "--expected-base", $base_rev,
            "--expected-patch-sha256", $patch_sha256
          ] else [] end),
        jump_target: $worktree
      }
    }')"; then
  log "cannot build a card from this context"
  exit 2
fi

# Contract check for the shared Decision Card schema (schema_version 1) plus
# pinned base_rev, patch_sha256, and diff_sha256 fields for digest-bound approval.
if ! printf '%s' "$card" | jq -e '
  def nonempty_string: type == "string" and length > 0;
  (keys == (["actions", "base_rev", "created_at", "diff_path", "diff_sha256",
             "id", "kind", "patch_sha256", "project", "proof_status",
             "schema_version", "severity", "summary", "title",
             "worktree_path"]))
  and .schema_version == 1
  and (.id | nonempty_string and test("^[a-z0-9][a-z0-9_-]{3,63}$"))
  and .kind == "speculative-fix"
  and (.title | nonempty_string)
  and (.summary | type == "array" and length > 0 and all(type == "string"))
  and (.severity | IN("warn", "critical", "info"))
  and (.project | nonempty_string)
  and (.created_at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$"))
  and (.proof_status | IN("verified", "pending", "failed"))
  and (.base_rev | type == "string")
  and (.patch_sha256 | type == "string")
  and (.diff_path | type == "string")
  and (.worktree_path | type == "string")
  and (.actions | keys == ["approve_cmd", "jump_target"])
  and (.actions.approve_cmd | type == "array" and all(type == "string"))
  and (.actions.jump_target | type == "string")
  and (if .proof_status == "verified"
       then (.base_rev | test("^[0-9a-f]{40}$"))
         and (.patch_sha256 | test("^[0-9a-f]{64}$"))
         and (.diff_path | nonempty_string)
         and (.actions.approve_cmd == [
               "speculative-apply-card",
               "--card-id", .id,
               "--expected-base", .base_rev,
               "--expected-patch-sha256", .patch_sha256
             ])
       else true end)
' >/dev/null; then
  log "card violates the Decision Card schema: $card"
  exit 1
fi

if [ "$dry_run" -eq 1 ]; then
  printf '%s\n' "$card"
  exit 0
fi

id="$(printf '%s' "$card" | jq -r '.id')"
mkdir -p "$cards_dir"
chmod 0700 "$cards_dir"
tmp="$(mktemp "$cards_dir/.$id.json.XXXXXX")"
printf '%s\n' "$card" >"$tmp"
chmod 0600 "$tmp"
mv -f "$tmp" "$cards_dir/$id.json"
log "wrote $cards_dir/$id.json"
printf '%s\n' "$card"
