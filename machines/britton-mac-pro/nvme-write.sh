# shellcheck shell=bash
# Sourced as the body of a Nix writeShellApplication.
if (( $# != 1 )); then
  echo 'Usage: mac-pro-nvme-write DESTINATION < REGULAR_FILE' >&2
  exit 64
fi
reject() {
  printf 'mac-pro-nvme-write: %s\n' "$1" >&2
  exit 66
}
[[ -f /proc/self/fd/0 ]] || reject 'stdin must be a regular file'
read -r -u 3 field offset 3</proc/self/fdinfo/0
[[ $field == pos: && $offset == 0 ]] || reject 'stdin must start at byte zero'
size=$(stat -Lc %s -- /proc/self/fd/0)

dir=.
name=$1
if [[ $name == */* ]]; then
  dir=${name%/*}
  dir=${dir:-/}
  name=${name##*/}
fi
[[ -n $name && $name != . && $name != .. ]] || reject 'expected a new filename'
[[ $dir == /* ]] || dir=./$dir
cd -P -- "$dir"
[[ $(stat -c %d -- .) == "$(stat -c %d -- /)" ]] || reject 'destination is not on the root filesystem'
[[ ! -e $name && ! -L $name ]] || reject 'destination already exists'

tmp=$(mktemp -- .mac-pro-nvme-write.XXXXXXXX)
trap 'rm -f -- "$tmp"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# Leave only the last partial Asahi page to buffered I/O.
page=16384
tail=$(( size % page ))
aligned=$(( size - tail ))
if (( aligned > 0 )); then
  dd of="$tmp" bs=64M iflag=fullblock,count_bytes count="$aligned" oflag=direct,nofollow status=none
fi
if (( tail > 0 )); then
  dd of="$tmp" bs="$page" iflag=fullblock,count_bytes count="$tail" oflag=append,nofollow conv=notrunc status=none
fi
[[ $(stat -c %s -- "$tmp") == "$size" ]] || reject 'input ended before the expected length'
sync -d -- "$tmp"
if (( tail > 0 )); then
  fadvise --advice dontneed -- "$tmp"
fi
ln -T -- "$tmp" "$name"
rm -- "$tmp"
trap - EXIT
sync -- .
