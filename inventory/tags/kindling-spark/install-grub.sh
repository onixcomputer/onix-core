#!/usr/bin/env bash
set -euo pipefail
uuid=@rootUuid@
if [[ ${1:-} == --update-grub ]]; then
  host=$2
  [[ $(findmnt -n -o UUID --target "$host") == "$uuid" ]]
  for fs in dev proc sys; do
    mount --rbind "/$fs" "$host/$fs"
    mount --make-rslave "$host/$fs"
  done
  chroot "$host" /usr/bin/env PATH=/usr/sbin:/usr/bin:/sbin:/bin /usr/sbin/update-grub
  exit 0
fi
system=$(readlink -f -- "$1")
host=/
if mountpoint -q /mnt/dgx-os; then host=/mnt/dgx-os; fi
[[ $(findmnt -n -o UUID --target "$host") == "$uuid" ]]
[[ -x "$host/usr/sbin/update-grub" ]]
if [[ -e "$host/etc/grub.d/42_spark_nixos" ]]; then
  grep -qF '# Managed by Spark NixOS host configuration.' "$host/etc/grub.d/42_spark_nixos"
fi
relative="/boot/spark-nixos/$(basename "$system")"
mkdir -p "$host$relative"
install -m 0644 "$system/kernel" "$host$relative/kernel"
install -m 0644 "$system/initrd" "$host$relative/initrd"
params=$(<"$system/kernel-params")
menu="$host/boot/spark-nixos/menu.cfg"
{
  for mode in normal trial; do
    id=spark-nixos
    title='Spark NixOS'
    extra=
    if [[ $mode == trial ]]; then
      id=spark-nixos-trial
      title='Spark NixOS (10 minute trial)'
      extra=nixos.trial
    fi
    printf "menuentry '%s' --id '%s' {\n" "$title" "$id"
    printf '  search --no-floppy --fs-uuid --set=root %s\n' "$uuid"
    printf '  linux %s/kernel init=%s/init root=UUID=%s rw %s %s\n' "$relative" "$system" "$uuid" "$params" "$extra"
    printf '  initrd %s/initrd\n}\n' "$relative"
  done
} >"$menu.tmp"
mv "$menu.tmp" "$menu"
printf '#!/bin/sh\n# Managed by Spark NixOS host configuration.\nexec cat /boot/spark-nixos/menu.cfg\n' >"$host/etc/grub.d/42_spark_nixos"
chmod 0755 "$host/etc/grub.d/42_spark_nixos"
if [[ $host == / ]]; then
  /usr/sbin/update-grub
else
  unshare --mount --propagation private "$0" --update-grub "$host"
fi
printf 'change: installed NixOS GRUB entries without changing the default or EFI\n'
printf 'undo: remove /etc/grub.d/42_spark_nixos on DGX OS, then run update-grub\n'
