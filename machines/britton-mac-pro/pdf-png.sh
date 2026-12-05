usage() {
  echo 'Usage: mac-pro-pdf-png [--jobs 1..64] FILE.pdf' >&2
  exit 64
}

jobs=32
while (( $# )); do
  case $1 in
    --jobs)
      (( $# >= 2 )) || usage
      case $2 in
        [1-9]|[1-5][0-9]|6[0-4]) jobs=$2 ;;
        *) usage ;;
      esac
      shift 2
      ;;
    --)
      shift
      break
      ;;
    -*) usage ;;
    *) break ;;
  esac
done
(( $# == 1 )) || usage

"$uclamp" -m 1024 -p $$

case $1 in
  /*) pdf=$1 ;;
  *) pdf=$PWD/$1 ;;
esac
if [[ ! -f $pdf || ! -r $pdf ]]; then
  printf 'Expected a readable PDF file: %q\n' "$pdf" >&2
  exit 66
fi
pages=$("$mutool" show "$pdf" trailer/Root/Pages/Count)
if [[ ! $pages =~ ^[1-9][0-9]{0,8}$ ]]; then
  echo 'PDF has no valid page count' >&2
  exit 65
fi

work=$(mktemp -d -- "$PWD/pdf-png.XXXXXX")
trap 'rm -f -- "$work"/page-*.png; rmdir -- "$work"' EXIT
export TMPDIR="$work"

render_page() {
  trap - EXIT
  local page=$1
  "$mutool" draw -q -F pnm -c rgb -r 600 -o - "$pdf" "$page" |
    "$loader" --preload "$zlib" "$pnmtopng" -force -compression=4 \
      -comp_mem_level=9 "-size=23622 23622 1" -srgbintent=perceptual -paeth \
      > "$work/page-$page.png"
}

status=0
pids=()
for ((page = 1; page <= pages; page++)); do
  render_page "$page" &
  pids+=("$!")
  if (( ${#pids[@]} >= jobs )); then
    wait "${pids[0]}" || status=$?
    pids=("${pids[@]:1}")
  fi
done
for pid in "${pids[@]}"; do
  wait "$pid" || status=$?
done
(( status == 0 )) || exit "$status"

trap - EXIT
printf '%s\n' "$work"
