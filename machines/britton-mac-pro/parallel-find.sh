usage() {
    printf '%s\n' 'Usage: mac-pro-parallel-find ABSOLUTE_DIRECTORY' >&2
    exit 64
}

(( $# == 1 )) && [[ $1 == /* ]] || usage
export LC_ALL=C
umask 077
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mapfile -d '' -t resolved < <(realpath -ez -- "$1" "$work")
(( ${#resolved[@]} == 2 )) || exit 1
root=${resolved[0]}
work_path=${resolved[1]}
[[ -d $root && $root != / && $root == "$1" ]] || usage
if [[ $work_path == "$root/"* ]]; then
    printf '%s\n' 'mac-pro-parallel-find: scratch directory must be outside the scanned tree' >&2
    exit 64
fi

jobs=4
: > "$work/direct"
# Preserve the original -xdev root when partitioning first-level directories.
"$gnuFind" "$root" -xdev -maxdepth 1 \( -type d -o -type f \) -printf '%D\0%y\0%p\0' |
    MAC_PRO_FIND_WORK=$work gawk -v jobs="$jobs" '
        BEGIN { RS = ORS = "\0"; out = ENVIRON["MAC_PRO_FIND_WORK"] }
        NR == 1 { dev = $0 }
        NR <= 3 { next }
        NR % 3 == 1 { same = ("d" $0) == ("d" dev) }
        NR % 3 == 2 { kind = $0 }
        NR % 3 == 0 {
            if (kind == "f") print > (out "/direct")
            else if (same) print > (out "/roots-" (n++ % jobs))
        }
        END { if (NR < 3 || NR % 3 != 0) exit 1 }
    '

pids=()
parts=("$work/direct")
for ((i=0;i<jobs;++i)); do
    if [[ -e $work/roots-$i ]]; then
        "$gnuFind" -files0-from "$work/roots-$i" -xdev -type f -print0 > "$work/part-$i" &
        pids+=("$!")
        parts+=("$work/part-$i")
    fi
done

status=0
for pid in "${pids[@]}"; do
    wait "$pid" || status=1
done
(( status == 0 )) || exit "$status"
cat -- "${parts[@]}"
