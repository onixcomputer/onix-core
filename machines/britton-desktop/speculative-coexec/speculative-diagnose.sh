#!/usr/bin/env bash
# Ask a local model for a minimal patch that fixes the staged failure. Reads the
# stage-sandbox JSON on stdin and writes it back with a `.diagnosis` object.
#
# Local-only by default (`SPECULATIVE_LLM_BACKENDS=qwen` against loopback
# Qwen3.8-27B). External/provider egress (including Underclass) is disabled
# unless `SPECULATIVE_ALLOW_PROVIDER_EGRESS=1` is explicitly set.
#
# Files cited in logs are read strictly as tracked regular Git blobs at the
# pinned `base_rev` (`git show "${base_rev}:${rel}"`), never by opening working
# tree paths or following symlinks. Logs and file excerpts are bounded and
# redacted before prompt assembly.
#
# SPECULATIVE_LLM_RESPONSE_FILE replaces the HTTP call with a recorded model
# reply, for deterministic tests of prompt assembly and reply parsing.
set -euo pipefail
umask 077

usage() {
  cat <<'EOF'
usage: speculative-diagnose [--state-dir DIR] [--timeout SECONDS]

Environment: SPECULATIVE_LLM_BACKENDS (default: "qwen"),
SPECULATIVE_ALLOW_PROVIDER_EGRESS (default: 0; set to 1 to allow non-local/Underclass egress),
SPECULATIVE_QWEN_URL, SPECULATIVE_QWEN_MODEL, SPECULATIVE_UNDERCLASS_URL,
SPECULATIVE_UNDERCLASS_MODEL, SPECULATIVE_UNDERCLASS_KEY_FILE,
SPECULATIVE_LLM_TIMEOUT, SPECULATIVE_LLM_MAX_TOKENS,
SPECULATIVE_CONTEXT_BYTES, SPECULATIVE_LLM_RESPONSE_FILE, SPECULATIVE_STATE_DIR.
EOF
}

state_root="${XDG_STATE_HOME:-$HOME/.local/state}"
state_dir="${SPECULATIVE_STATE_DIR:-$state_root/speculative-coexec}"
backends="${SPECULATIVE_LLM_BACKENDS:-qwen}"
allow_provider_egress="${SPECULATIVE_ALLOW_PROVIDER_EGRESS:-0}"
qwen_url="${SPECULATIVE_QWEN_URL:-http://127.0.0.1:8000/v1}"
qwen_model="${SPECULATIVE_QWEN_MODEL:-}"
underclass_url="${SPECULATIVE_UNDERCLASS_URL:-http://127.0.0.1:8080/v1}"
underclass_model="${SPECULATIVE_UNDERCLASS_MODEL:-opencode-go/glm-5.3-flash}"
underclass_key_file="${SPECULATIVE_UNDERCLASS_KEY_FILE:-}"
request_timeout="${SPECULATIVE_LLM_TIMEOUT:-240}"
connect_timeout=5
max_tokens="${SPECULATIVE_LLM_MAX_TOKENS:-4096}"
context_bytes="${SPECULATIVE_CONTEXT_BYTES:-49152}"
max_log_bytes=16384
response_file="${SPECULATIVE_LLM_RESPONSE_FILE:-}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --state-dir) state_dir="$2"; shift 2 ;;
    --timeout) request_timeout="$2"; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    *) echo "speculative-diagnose: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

log() {
  echo "speculative-diagnose: $*" >&2
}

valid_id() {
  [[ "$1" =~ ^[a-z0-9][a-z0-9_-]{3,63}$ ]]
}

valid_sha40() {
  [[ "$1" =~ ^[0-9a-f]{40}$ ]]
}

is_loopback_url() {
  [[ "$1" =~ ^https?://(127\.0\.0\.1|localhost|\[::1\])(:[0-9]+)?(/|$) ]]
}

write_file_private() {
  local src="$1" dest="$2" dir tmp
  dir="$(dirname "$dest")"
  mkdir -p "$dir"
  chmod 0700 "$dir"
  tmp="$(mktemp "$dir/.tmp.XXXXXX")"
  cat "$src" >"$tmp"
  chmod 0600 "$tmp"
  mv -f "$tmp" "$dest"
}

if command -v speculative-redact >/dev/null 2>&1; then
  redact_cmd=(speculative-redact --max-line-chars 512)
else
  redact_cmd=(bash "$(dirname "${BASH_SOURCE[0]}")/speculative-redact.sh" --max-line-chars 512)
fi

context="$(cat)"
id="$(printf '%s' "$context" | jq -r '.failure.id // empty')"
sandbox="$(printf '%s' "$context" | jq -r '.sandbox.path // empty')"
base_rev="$(printf '%s' "$context" | jq -r '.sandbox.base_rev // .base_rev // .repo_head // empty')"

if [ -z "$id" ] || [ -z "$sandbox" ] || [ ! -d "$sandbox" ]; then
  log "context needs .failure.id and an existing .sandbox.path"
  exit 2
fi
if ! valid_id "$id"; then
  log "refusing invalid failure id: $id"
  exit 2
fi
if ! valid_sha40 "$base_rev"; then
  log "context lacks a pinned 40-char base_rev"
  exit 2
fi
if ! git -C "$sandbox" cat-file -e "${base_rev}^{commit}" 2>/dev/null; then
  log "pinned base_rev $base_rev is not present in sandbox $sandbox"
  exit 2
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$state_dir/prompts" "$state_dir/patches" "$state_dir/replies"
chmod 0700 "$state_dir" "$state_dir/prompts" "$state_dir/patches" "$state_dir/replies"

# Repository files the failure names. Nix traces cite /nix/store/<hash>-source/
# copies of the flake; map those and absolute sandbox paths back to repo paths.
# Unit failures cite no files, so search the pinned commit tree for the unit's
# base name.
printf '%s' "$context" | jq -r '.failure.log_tail[]?' \
  | head -c "$max_log_bytes" \
  | "${redact_cmd[@]}" >"$work/log"

{
  grep -oE '/nix/store/[a-z0-9]{32}-source/[A-Za-z0-9._/+-]+' "$work/log" \
    | sed -E 's#^/nix/store/[a-z0-9]{32}-source/##' || true
  awk -v pfx="$sandbox/" '
    {
      s = $0
      while ((i = index(s, pfx)) > 0) {
        s = substr(s, i + length(pfx))
        if (match(s, /^[A-Za-z0-9._\/+-]+/)) {
          print substr(s, RSTART, RLENGTH)
          s = substr(s, RSTART + RLENGTH)
        }
      }
    }
  ' "$work/log" || true
} | sed -E 's/:[0-9]+(:[0-9]+)?$//' | awk '!seen[$0]++' >"$work/cited"

source_kind="$(printf '%s' "$context" | jq -r '.failure.source')"
subject="$(printf '%s' "$context" | jq -r '.failure.subject')"
if [ "$source_kind" = systemd ] || [ "$source_kind" = systemd-user ]; then
  unit_base="${subject%.*}"
  if [ -n "$unit_base" ]; then
    git -C "$sandbox" grep -l -F -- "$unit_base" "$base_rev" -- '*.nix' 2>/dev/null \
      | sed "s#^${base_rev}:##" \
      | head -n 4 >>"$work/cited" || true
  fi
fi

# Read ONLY tracked regular Git blobs at $base_rev (mode 100644/100755); reject
# leading /, .., ./, //, symlinks (120000), submodules (160000), and untracked
# files. Never open working-tree paths directly.
: >"$work/files"
while IFS= read -r rel; do
  [ -n "$rel" ] || continue
  case "$rel" in
    /* | *..* | *[[:space:]]*) continue ;;
  esac
  case "/$rel/" in
    */../* | */./* | *//*) continue ;;
  esac
  mode="$(git -C "$sandbox" ls-tree --format='%(objectmode)' -- "$base_rev" "$rel" 2>/dev/null | head -n 1 || true)"
  case "$mode" in
    100644 | 100755) ;;
    *) continue ;;
  esac
  if [ "$(wc -c <"$work/files")" -ge "$context_bytes" ]; then
    break
  fi
  {
    printf '=== %s ===\n' "$rel"
    git -C "$sandbox" show "${base_rev}:${rel}" 2>/dev/null \
      | head -c 16384 \
      | "${redact_cmd[@]}"
    printf '\n'
  } >>"$work/files"
done < <(awk '!seen[$0]++' "$work/cited")
head -c "$context_bytes" "$work/files" >"$work/files.bounded"

cat >"$work/system" <<'EOF'
You repair a NixOS flake repository. You receive one failure (a failed systemd
unit or a failing `nix eval`) with its log tail and the repository files it
cites. Propose the smallest change that fixes the root cause. Never weaken a
check, delete a service, or silence an error to make the failure disappear.
If the fix needs anything outside the shown files, or you are not confident,
answer with an empty patch.

Reply in exactly this format:
EXPLANATION:
<two to four sentences: the cause and what the patch changes>
PATCH:
```diff
<a unified diff against the repository root, paths prefixed a/ and b/, or nothing>
```
EOF

{
  printf 'Failure source: %s\nSubject: %s\nSummary: %s\nBase revision: %s\n\nLog tail:\n' \
    "$source_kind" "$subject" "$(printf '%s' "$context" | jq -r '.failure.summary')" "$base_rev"
  cat "$work/log"
  printf '\nRepository files:\n'
  cat "$work/files.bounded"
} >"$work/user"
prompt_path="$state_dir/prompts/$id.txt"
write_file_private "$work/user" "$prompt_path"

# chat BASE_URL MODEL KEY_FILE OUTPUT -> 0 when OUTPUT holds the reply text.
chat() {
  local url="$1" model="$2" key_file="$3" out="$4" auth=() err_snippet
  rm -f "$work/auth"
  if [ -n "$key_file" ]; then
    if [ ! -r "$key_file" ]; then
      log "key file $key_file is unreadable"
      return 1
    fi
    auth=(--header "@$work/auth")
    (
      umask 077
      printf 'Authorization: Bearer %s\n' "$(tr -d '\n' <"$key_file")" >"$work/auth"
    )
    chmod 0600 "$work/auth"
  fi
  jq -n --arg model "$model" --rawfile system "$work/system" --rawfile user "$work/user" \
    --argjson max_tokens "$max_tokens" \
    '{model: $model, temperature: 0, max_tokens: $max_tokens, stream: false,
      messages: [{role: "system", content: $system}, {role: "user", content: $user}]}' \
    >"$work/request.json"
  if ! curl --silent --show-error --fail-with-body \
    --connect-timeout "$connect_timeout" --max-time "$request_timeout" \
    "${auth[@]}" --header 'Content-Type: application/json' \
    --data-binary "@$work/request.json" "$url/chat/completions" >"$work/response.json"; then
    rm -f "$work/auth"
    err_snippet="$(head -c 300 "$work/response.json" 2>/dev/null | "${redact_cmd[@]}" || true)"
    log "request to $url failed: $err_snippet"
    return 1
  fi
  rm -f "$work/auth"
  jq -er '.choices[0].message.content // empty' "$work/response.json" >"$out"
}

served_model() {
  curl --silent --fail --connect-timeout "$connect_timeout" --max-time 10 "$1/models" \
    | jq -er '.data[0].id'
}

reply="$work/reply"
backend=""
model=""
failure_reasons=()
if [ -n "$response_file" ]; then
  cp "$response_file" "$reply"
  backend="recorded"
  model="$(basename "$response_file")"
else
  for candidate in $backends; do
    case "$candidate" in
      qwen)
        if ! is_loopback_url "$qwen_url" && [ "$allow_provider_egress" != "1" ]; then
          log "refusing non-loopback qwen URL without SPECULATIVE_ALLOW_PROVIDER_EGRESS=1: $qwen_url"
          failure_reasons+=("qwen: non-loopback URL blocked")
          continue
        fi
        model="$qwen_model"
        if [ -z "$model" ] && ! model="$(served_model "$qwen_url")"; then
          failure_reasons+=("qwen: no served model at $qwen_url")
          continue
        fi
        if chat "$qwen_url" "$model" "" "$reply"; then backend=qwen; break; fi
        failure_reasons+=("qwen: request failed")
        ;;
      underclass)
        if [ "$allow_provider_egress" != "1" ]; then
          log "skipping underclass backend: set SPECULATIVE_ALLOW_PROVIDER_EGRESS=1 to permit provider egress"
          failure_reasons+=("underclass: provider egress disabled")
          continue
        fi
        model="$underclass_model"
        if chat "$underclass_url" "$model" "$underclass_key_file" "$reply"; then backend=underclass; break; fi
        failure_reasons+=("underclass: request failed")
        ;;
      *)
        log "unknown backend: $candidate"
        exit 2
        ;;
    esac
  done
fi

explanation=""
has_patch=false
transient=false
patch_path="$state_dir/patches/$id.diff"
rm -f "$patch_path"
reason=""
if [ -z "$backend" ]; then
  model=""
  transient=true
  reason="no model backend answered ($(IFS=';'; echo "${failure_reasons[*]}"))"
else
  write_file_private "$reply" "$state_dir/replies/$id.txt"
  explanation="$(awk '/^EXPLANATION:/ { on = 1; sub(/^EXPLANATION:[[:space:]]*/, ""); if (length) print; next }
                      /^PATCH:/ { on = 0 }
                      on { print }' "$reply" | sed -e '/^[[:space:]]*$/d')"
  awk '/^```diff[[:space:]]*$/ { on = 1; next }
       on && /^```[[:space:]]*$/ { exit }
       on { print }' "$reply" >"$work/patch"
  if grep -qE '^(\+\+\+|---) ' "$work/patch" && grep -qE '^@@ ' "$work/patch"; then
    write_file_private "$work/patch" "$patch_path"
    has_patch=true
  else
    reason="the model reply carried no unified diff"
  fi
fi

patch_sha=""
if [ "$has_patch" = true ]; then
  patch_sha="$(sha256sum "$patch_path" | cut -c1-64)"
fi

printf '%s' "$context" | jq -c \
  --arg backend "$backend" --arg model "$model" --arg explanation "$explanation" \
  --argjson has_patch "$has_patch" --argjson transient "$transient" \
  --arg patch_path "$patch_path" --arg patch_sha "$patch_sha" \
  --arg base_rev "$base_rev" --arg reason "$reason" --arg prompt_path "$prompt_path" \
  '.diagnosis = {
    backend: (if $backend == "" then null else $backend end),
    model: (if $model == "" then null else $model end),
    explanation: $explanation,
    has_patch: $has_patch,
    transient: $transient,
    base_rev: $base_rev,
    patch_path: (if $has_patch then $patch_path else null end),
    patch_sha256: (if $has_patch then $patch_sha else null end),
    prompt_path: $prompt_path,
    reason: (if $reason == "" then null else $reason end)
  }'
