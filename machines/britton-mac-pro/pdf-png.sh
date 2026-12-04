if (( $# != 1 )); then
  echo 'Usage: /etc/mac-pro-pdf-png FILE.pdf' >&2
  exit 64
fi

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

for ((page = 1; page <= pages; page += 2)); do
  render_page "$page" &
  first=$!
  if (( page < pages )); then
    render_page "$((page + 1))" &
    second=$!
    status=0
    wait "$first" || status=$?
    wait "$second" || status=$?
    if (( status != 0 )); then exit "$status"; fi
  else
    wait "$first"
  fi
done

trap - EXIT
printf '%s\n' "$work"
