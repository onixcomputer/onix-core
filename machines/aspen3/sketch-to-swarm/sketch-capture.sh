# sketch-capture: capture a pen sketch (and optionally a spoken intent) for
# sketch-compile.
#
# Usage:
#   sketch-capture [--region | --file PATH [--page N] | --latest-rnote | --clipboard]
#                  [--voice [--voice-seconds N] | --voice-file WAV | --note TEXT]
#                  [--project NAME] [--no-mneme]
#   sketch-capture --stop-voice     end a voice note in progress early
#
# Sources:
#   --region        select a screen region with slurp and grab it with grim
#   --file PATH     a PNG/JPEG/WebP image, a PDF (--page, default 1), an
#                   Xournal++ .xopp (--page, default 1) or an Rnote .rnote
#                   (--page, default the last page)
#   --latest-rnote  the newest .rnote/.xopp/.png under ~/Notes, ~/Documents
#                   and ~/Pictures ($ONIX_SKETCH_SEARCH_DIRS, colon-separated)
#   --clipboard     the image on the Wayland clipboard
# Without a source flag, $ONIX_SKETCH_SOURCE (region | latest-rnote |
# clipboard | file:PATH) decides; it defaults to latest-rnote.
#
# The sketch is normalized to a PNG of at most $ONIX_SKETCH_MAX_EDGE (2048)
# pixels per side at $ONIX_SKETCH_STATE/sessions/<id>/sketch.png (default
# $XDG_STATE_HOME/onix-sketch/sessions/<id>/sketch.png). --voice records up to
# $ONIX_SKETCH_VOICE_SECONDS (20) seconds with pw-record and transcribes it
# with `earwig transcribe`. When the Mneme vault exists
# ($ONIX_SKETCH_MNEME_ROOT, default ~/.local/share/mneme) the PNG is also
# retained with `mneme image import` in $ONIX_SKETCH_MNEME_SCOPE
# (project:inbox).
#
# stdout: one line of capture manifest JSON (also saved as capture.json),
# the input of `sketch-compile compile --capture -`.

state_root="${ONIX_SKETCH_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/onix-sketch}"
sessions_root="$state_root/sessions"
runtime_dir="${XDG_RUNTIME_DIR:-/tmp}/onix-sketch"
voice_pid_file="$runtime_dir/voice.pid"
max_edge="${ONIX_SKETCH_MAX_EDGE:-2048}"
voice_seconds="${ONIX_SKETCH_VOICE_SECONDS:-20}"
mneme_root="${ONIX_SKETCH_MNEME_ROOT:-$HOME/.local/share/mneme}"
mneme_scope="${ONIX_SKETCH_MNEME_SCOPE:-project:inbox}"
search_dirs="${ONIX_SKETCH_SEARCH_DIRS:-$HOME/Notes:$HOME/Documents:$HOME/Pictures}"

usage() {
  cat >&2 <<'EOF'
usage: sketch-capture [--region | --file PATH [--page N] | --latest-rnote | --clipboard]
                      [--voice [--voice-seconds N] | --voice-file WAV | --note TEXT]
                      [--project NAME] [--no-mneme]
       sketch-capture --stop-voice
EOF
  exit 2
}

die() {
  echo "sketch-capture: $*" >&2
  exit 1
}

log() {
  echo "sketch-capture: $*" >&2
}

notify() {
  notify-send -a "Sketch to Swarm" -u "${2:-low}" "Sketch to Swarm" "$1" 2>/dev/null || true
}

source_kind=""
source_path=""
page=""
voice=0
voice_file=""
note="${ONIX_SKETCH_NOTE:-}"
project="${ONIX_SKETCH_PROJECT:-}"
use_mneme=1
case "${ONIX_SKETCH_VOICE:-}" in 1 | true | yes) voice=1 ;; esac

while [ "$#" -gt 0 ]; do
  case "$1" in
    --region) source_kind=region ;;
    --latest-rnote) source_kind=latest ;;
    --clipboard) source_kind=clipboard ;;
    --file)
      [ "$#" -ge 2 ] || usage
      source_kind="file"
      source_path="$2"
      shift
      ;;
    --page)
      [ "$#" -ge 2 ] || usage
      page="$2"
      shift
      ;;
    --voice) voice=1 ;;
    --voice-seconds)
      [ "$#" -ge 2 ] || usage
      voice_seconds="$2"
      shift
      ;;
    --voice-file)
      [ "$#" -ge 2 ] || usage
      voice_file="$2"
      shift
      ;;
    --note)
      [ "$#" -ge 2 ] || usage
      note="$2"
      shift
      ;;
    --project)
      [ "$#" -ge 2 ] || usage
      project="$2"
      shift
      ;;
    --no-mneme) use_mneme=0 ;;
    --stop-voice)
      if [ -s "$voice_pid_file" ]; then
        kill -INT "$(cat "$voice_pid_file")" 2>/dev/null || true
      fi
      exit 0
      ;;
    -h | --help) usage ;;
    *) usage ;;
  esac
  shift
done

if [ -z "$source_kind" ]; then
  env_source="${ONIX_SKETCH_SOURCE:-latest-rnote}"
  case "$env_source" in
    region) source_kind=region ;;
    latest-rnote) source_kind=latest ;;
    clipboard) source_kind=clipboard ;;
    file:*)
      source_kind="file"
      source_path="${env_source#file:}"
      ;;
    *) die "unknown ONIX_SKETCH_SOURCE '$env_source'" ;;
  esac
fi
case "$page" in *[!0-9]* | 0) die "--page must be a positive integer" ;; esac
case "$voice_seconds" in "" | *[!0-9]* | 0) die "--voice-seconds must be a positive integer" ;; esac

if [ -n "${ONIX_SKETCH_SESSION_ID:-}" ]; then
  id="$ONIX_SKETCH_SESSION_ID"
  if [[ ! "$id" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{2,63}$ ]] || [[ "$id" == *".."* ]]; then
    die "invalid ONIX_SKETCH_SESSION_ID '$id'"
  fi
else
  id="$(date -u +%Y%m%dT%H%M%SZ)-$(od -An -N2 -tx1 /dev/urandom | tr -d ' \n')"
fi

[ ! -L "$state_root" ] || die "refusing symlink state root $state_root"
[ ! -L "$sessions_root" ] || die "refusing symlink sessions root $sessions_root"
[ ! -L "$runtime_dir" ] || die "refusing symlink runtime dir $runtime_dir"
session="$sessions_root/$id"
[ ! -L "$session" ] || die "refusing symlink session dir $session"
if [ -n "${ONIX_SKETCH_SESSION_ID:-}" ] && [ -e "$session" ]; then
  die "session $id already exists"
fi
work="$session/work"
mkdir -p "$work" "$runtime_dir"
chmod 700 "$state_root" "$sessions_root" "$session" "$runtime_dir"
sketch="$session/sketch.png"
[ ! -L "$sketch" ] || die "refusing symlink $sketch"

newest_sketch() {
  local dir found=""
  local -a roots=()
  IFS=: read -r -a dirs <<<"$search_dirs"
  for dir in "${dirs[@]}"; do
    [ -d "$dir" ] && roots+=("$dir")
  done
  [ "${#roots[@]}" -gt 0 ] || die "none of $search_dirs exists"
  found="$(find "${roots[@]}" -maxdepth 4 -type f \
    \( -name '*.rnote' -o -name '*.xopp' -o -name '*.png' \) \
    -printf '%T@\t%p\n' 2>/dev/null | sort -rn | head -n 1 | cut -f2-)"
  [ -n "$found" ] || die "no .rnote, .xopp or .png file under $search_dirs"
  printf '%s\n' "$found"
}

pdf_page_png() {
  # $1: pdf, $2: page
  pdftoppm -png -r 110 -f "$2" -l "$2" -singlefile "$1" "$work/page" ||
    die "pdftoppm could not render page $2 of $1"
  printf '%s\n' "$work/page.png"
}

rnote_png() {
  local file="$1" pages count
  rnote-cli export doc-pages --output-dir "$work/rnote" --output-file-stem page \
    --export-format png --on-conflict overwrite "$file" >&2 ||
    die "rnote-cli could not export $file"
  mapfile -t pages < <(find "$work/rnote" -maxdepth 1 -name '*.png' | sort -V)
  count="${#pages[@]}"
  [ "$count" -gt 0 ] || die "$file has no pages"
  if [ -z "$page" ]; then
    printf '%s\n' "${pages[count - 1]}"
  elif [ "$page" -ge 1 ] && [ "$page" -le "$count" ]; then
    printf '%s\n' "${pages[page - 1]}"
  else
    die "$file has $count pages; --page $page is out of range"
  fi
}

raster_of() {
  # Print a raster image path for any supported source file.
  local file="$1"
  [ -f "$file" ] || die "$file does not exist"
  case "${file,,}" in
    *.png | *.jpg | *.jpeg | *.webp) printf '%s\n' "$file" ;;
    *.pdf) pdf_page_png "$file" "${page:-1}" ;;
    *.xopp)
      xournalpp --create-pdf="$work/xopp.pdf" "$file" >&2 ||
        die "xournalpp could not export $file"
      pdf_page_png "$work/xopp.pdf" "${page:-1}"
      ;;
    *.rnote) rnote_png "$file" ;;
    *) die "unsupported sketch file $file (png, jpg, webp, pdf, xopp, rnote)" ;;
  esac
}

case "$source_kind" in
  region)
    geometry="$(slurp)" || die "region selection cancelled"
    grim -g "$geometry" "$work/region.png" || die "grim could not capture $geometry"
    raster="$work/region.png"
    source_path=""
    ;;
  clipboard)
    types="$(wl-paste --list-types 2>/dev/null || true)"
    if printf '%s\n' "$types" | grep -qx 'image/png'; then
      clip_type=image/png
    else
      clip_type="$(printf '%s\n' "$types" | grep -m1 '^image/' || true)"
    fi
    [ -n "$clip_type" ] || die "the clipboard holds no image"
    wl-paste --no-newline --type "$clip_type" >"$work/clipboard.img" ||
      die "could not read the $clip_type clipboard image"
    raster="$work/clipboard.img"
    ;;
  latest)
    source_path="$(newest_sketch)"
    log "newest sketch: $source_path"
    raster="$(raster_of "$source_path")"
    ;;
  file)
    source_path="$(realpath -e "$source_path")" || die "$source_path does not exist"
    raster="$(raster_of "$source_path")"
    ;;
esac

# Normalize to PNG, bounded so the base64 payload stays small for the model.
magick "$raster" -auto-orient -resize "${max_edge}x${max_edge}>" "PNG:$sketch" ||
  die "could not convert $raster to PNG"
chmod 600 "$sketch"

record_voice() {
  local wav="$session/voice.wav"
  notify "Speak your intent (up to ${voice_seconds}s)… tap \"Stop voice note\" when done."
  log "recording up to ${voice_seconds}s of voice intent"
  # timeout relays SIGINT to pw-record, which then finalizes the WAV header.
  timeout -s INT "$voice_seconds" \
    pw-record --rate 16000 --channels 1 --format s16 "$wav" >/dev/null 2>&1 &
  echo $! >"$voice_pid_file"
  wait "$(cat "$voice_pid_file")" || true
  rm -f "$voice_pid_file"
  [ -s "$wav" ] || die "no audio was recorded"
  printf '%s\n' "$wav"
}

voice_wav=""
if [ -n "$voice_file" ]; then
  voice_wav="$(realpath -e "$voice_file")" || die "$voice_file does not exist"
elif [ "$voice" = 1 ]; then
  voice_wav="$(record_voice)"
fi

transcript=""
if [ -n "$voice_wav" ]; then
  command -v earwig >/dev/null || die "earwig is not installed; use --note instead"
  notify "Transcribing…"
  transcript="$(earwig transcribe "$voice_wav" 2>"$session/transcribe.log" |
    sed '/^[[:space:]]*$/d' || true)"
  [ -n "$transcript" ] || die "no speech recognized; see $session/transcribe.log"
  printf '%s\n' "$transcript" >"$session/transcript.txt"
fi

intent="$note"
if [ -n "$transcript" ]; then
  intent="${intent:+$intent$'\n'}$transcript"
fi

mneme_json="null"
if [ "$use_mneme" = 1 ] && command -v mneme >/dev/null && [ -d "$mneme_root/working" ]; then
  key="onix-sketch-$(sha256sum "$sketch" | cut -c1-32)"
  caption="$(printf '%s' "${intent:-Sketch $id}" | tr '\n' ' ' | cut -c1-120)"
  if mneme image import --scope "$mneme_scope" --actor "${USER:-brittonr}" \
    --idempotency-key "$key" --caption "$caption" \
    "$mneme_root" "$sketch" >"$session/mneme.json" 2>"$session/mneme.log"; then
    mneme_json="$(jq -c . "$session/mneme.json")"
  else
    log "mneme image import failed (kept locally): $(cat "$session/mneme.log")"
  fi
fi

rm -rf "$work"
capture_json="$(jq -cn \
  --arg id "$id" \
  --arg dir "$session" \
  --arg image "$sketch" \
  --arg kind "$source_kind" \
  --arg path "$source_path" \
  --arg intent "$intent" \
  --arg note "$note" \
  --arg transcript "$transcript" \
  --arg voice "$voice_wav" \
  --arg project "$project" \
  --arg created "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --argjson mneme "$mneme_json" \
  '{schema_version: 1, id: $id, dir: $dir, image: $image,
    source: {kind: $kind, path: (if $path == "" then null else $path end)},
    intent: $intent, note: $note,
    voice: (if $voice == "" then null else {wav: $voice, transcript: $transcript} end),
    project: (if $project == "" then null else $project end),
    mneme: $mneme, created_at: $created}')"
capture_tmp="$(mktemp "$session/.capture.json.XXXXXX")"
chmod 600 "$capture_tmp"
printf '%s\n' "$capture_json" >"$capture_tmp"
[ ! -L "$session/capture.json" ] || die "refusing symlink $session/capture.json"
mv -f "$capture_tmp" "$session/capture.json"
printf '%s\n' "$capture_json"
