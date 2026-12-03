# shellcheck shell=bash
# Sourced as the body of a Nix writeShellApplication.
fail() {
  printf 'Mac Pro boot: %s\n' "$*" >&2
  exit 1
}

esp=/boot
menu=$esp/EFI/BOOT/grub.cfg
recovery=$esp/EFI/BOOT/grub-recovery.cfg
originalHash=7fc547db8c4a47ddabaed8fd2151a46fda4d022780ff510e3d878af00fe3a77e
originalSystem=/nix/store/5nid8praajdw9fqz3jqmk1yryjlmrxl8-nixos-system-britton-mac-pro-26.11.20261124.58d0d3e
originalRoot=/nix/var/nix/gcroots/britton-mac-pro-recovery

tr '\0' '\n' </proc/device-tree/compatible | grep -Fx apple,j180d >/dev/null || fail 'not the Asahi Mac Pro'
check_mount() {
  local device
  device=$(readlink -e "/dev/disk/by-partuuid/$2") || fail "missing partition $2"
  [[ -b $device && $(findmnt -n -o SOURCE,FSTYPE --mountpoint "$1") == "$device $3" ]] || fail "wrong mount at $1"
}
check_mount / "${rootPartuuid:?missing root PARTUUID}" ext4
check_mount "$esp" "${espPartuuid:?missing ESP PARTUUID}" vfat
[[ $(findmnt -n -o UUID --mountpoint "$esp") == 08D3-19F8 ]] || fail 'unexpected ESP filesystem UUID'

check_hash() { printf '%s  %s\n' "$1" "$2" | sha256sum --check --status; }
check_hash f4ce681bdb07cc897eb997a37858712b1ffc48ae1b4770e4d05b982ecffb1f23 "$esp/m1n1/boot.bin" || fail 'unexpected m1n1 binary'
check_hash d243f984b6f7a0ab2579c2492cd485c1b762ba56d54ed544bff0d2b858fcf0df "$esp/EFI/BOOT/BOOTAA64.EFI" || fail 'unexpected GRUB binary'
[[ -s $esp/vendorfw/firmware.cpio && -s $esp/EFI/BOOT/grub-installer.cfg ]] || fail 'missing vendor firmware or installer rescue'

system=$(readlink -e "${1:?missing system toplevel}")
[[ $system =~ ^/nix/store/[a-z0-9]{32}-nixos-system-britton-mac-pro-[a-zA-Z0-9.+_-]+$ ]] || fail 'wrong system toplevel'
[[ -x $system/init && -s $system/kernel && -s $system/initrd && -x $originalSystem/init ]] || fail 'incomplete boot or recovery closure'
params=$(<"$system/kernel-params")
[[ $params != *$'\n'* && " $params " == *' root=fstab '* ]] || fail 'unexpected kernel command line'

# Clan invokes the hook for both boot and switch. Keep that idempotent and
# serialize writers so only the slot not selected by GRUB can be overwritten.
exec 9>/run/lock/britton-mac-pro-boot.lock
flock -x 9
slot=1
if check_hash "$originalHash" "$menu"; then
  if [[ ! -e $recovery ]]; then
    cp -- "$menu" "$recovery.new"
    sync -f "$esp"
    mv -T -- "$recovery.new" "$recovery"
  fi
else
  IFS= read -r header <"$menu"
  case $header in
  '# onix-mac-pro-slot=1') slot=2 ;;
  '# onix-mac-pro-slot=2') slot=1 ;;
  *) fail 'unrecognized GRUB configuration' ;;
  esac
fi
check_hash "$originalHash" "$recovery" || fail 'original recovery menu is missing or altered'
if [[ ! -L $originalRoot ]]; then ln -s -- "$originalSystem" "$originalRoot"; fi
[[ $(readlink "$originalRoot") == "$originalSystem" ]] || fail 'unexpected recovery GC root'

if [[ $slot == 1 ]]; then previous=2; else previous=1; fi
if grep -Fxq "# onix-mac-pro-system=$system" "$menu" &&
  cmp -s "$system/kernel" "$esp/EFI/onix-nixos/$previous/kernel.efi" &&
  cmp -s "$system/initrd" "$esp/EFI/onix-nixos/$previous/initrd.efi"; then
  exit 0
fi

entry=/EFI/onix-nixos/$slot
mkdir -p -- "$esp$entry"
# r[impl onix.britton-mac-pro.efi-payload-reuse]
# Userspace-only generations can reuse images already staged in this slot.
stage_payload() {
  cmp -s -- "$1" "$2" || cp -- "$1" "$2"
}
stage_payload "$system/kernel" "$esp$entry/kernel.efi"
stage_payload "$system/initrd" "$esp$entry/initrd.efi"
cat >"$menu.new" <<EOF
# onix-mac-pro-slot=$slot
# onix-mac-pro-system=$system
set timeout=7
set default=0
terminal_input console
terminal_output console

menuentry 'NixOS (Clan)' {
  search --no-floppy --fs-uuid --set=root 08D3-19F8
  linux $entry/kernel.efi init=$system/init $params panic=0 plymouth.enable=0 systemd.show_status=1 rd.systemd.show_status=1
  initrd $entry/initrd.efi
}

menuentry 'Original NixOS and internal installer (rescue)' {
  search --no-floppy --fs-uuid --set=root 08D3-19F8
  configfile /EFI/BOOT/grub-recovery.cfg
}
EOF
sync -f "$esp"
mv -T -- "$menu.new" "$menu"
sync -f "$esp"
printf 'Registered %s in the existing GRUB (slot %s)\n' "$system" "$slot"
