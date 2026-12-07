#!/usr/bin/env bash
# Redact secret-shaped text from stdin and cap each line's length, so journal
# tails and file excerpts can enter a speculative context, a retained prompt or
# a model request. Private-key blocks collapse to one marker; bearer and basic
# credentials, URL userinfo, secret-named assignments and well-known token
# shapes are replaced with [REDACTED]. This is a best-effort filter for text
# that is already bounded, not a guarantee that nothing sensitive remains.
set -euo pipefail

usage() {
  cat <<'EOF'
usage: speculative-redact [--max-line-chars N]

Reads text on stdin and writes the redacted text on stdout.
EOF
}

max_line_chars=512

while [ "$#" -gt 0 ]; do
  case "$1" in
    --max-line-chars) max_line_chars="$2"; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    *) echo "speculative-redact: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$max_line_chars" in
  '' | *[!0-9]*) echo "speculative-redact: --max-line-chars must be a number" >&2; exit 2 ;;
esac

secret_names='[A-Za-z0-9_.-]*(password|passwd|passphrase|secret|token|api[_-]?key|apikey|access[_-]?key|private[_-]?key|client[_-]?secret|credentials?|cookie|session[_-]?id)[A-Za-z0-9_.-]*'

awk '
  /-----BEGIN [A-Z0-9 ]*PRIVATE KEY( BLOCK)?-----/ {
    print "[REDACTED PRIVATE KEY]"
    if ($0 !~ /-----END /) { inkey = 1 }
    next
  }
  inkey { if ($0 ~ /-----END /) { inkey = 0 }; next }
  { print }
' | sed -E \
  -e 's#(authorization|proxy-authorization)([[:space:]"'"'"']*[:=][[:space:]"'"'"']*)[^[:space:]"'"'"',;]+([[:space:]]+[^[:space:]"'"'"',;]+)?#\1\2[REDACTED]#Ig' \
  -e 's#\b(bearer|basic|token)[[:space:]]+[A-Za-z0-9._~+/=-]{8,}#\1 [REDACTED]#Ig' \
  -e 's#([a-z][a-z0-9+.-]*://)[^/@[:space:]:]+:[^/@[:space:]]+@#\1[REDACTED]@#Ig' \
  -e "s#(${secret_names})([\"']?[[:space:]]*[:=][[:space:]]*)(\"[^\"]*\"|'[^']*'|[^[:space:],;]+)#\\1\\3[REDACTED]#Ig" \
  -e 's#\b(gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9_-]{20,}|xox[abposr]-[A-Za-z0-9-]{10,}|hf_[A-Za-z0-9]{30,}|AKIA[0-9A-Z]{16}|AGE-SECRET-KEY-1[0-9A-Z]{50,})#[REDACTED]#g' \
  -e 's#\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}#[REDACTED]#g' \
  | awk -v max="$max_line_chars" '
      length($0) > max { print substr($0, 1, max) " [truncated]"; next }
      { print }
    '
