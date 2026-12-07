## Enrollment

- [x] [serial] Register the Mac for first activation and evaluate its pinned Darwin closure. r[onix.britton-mac-pro.darwin]
- [x] [serial] Bootstrap native Nix, build and activate the closure on the existing macOS install. r[onix.britton-mac-pro.darwin]
  - `Mac14,8` built `/nix/store/z9pa99n9pdi8blshinxq895lm3fgnich-darwin-system-26.11.bb0b90d` natively. Both the system profile (`system-1-link`) and `/run/current-system` resolve to it. macOS remains 27.2.1; the Nix daemon responds as 2.34.9.
- [x] [serial] Verify the active generation, daemon, admin account, and scoped key-only SSH access. r[onix.britton-mac-pro.access]
  - `brittonr` retained UID 501, GID 20, `/bin/zsh`, home, and admin membership. Both accounts advertise only `publickey`; each managed key file contains just the fleet operator key. Fresh root SSH worked through Aspen3 after removal of the temporary bootstrap key.

## Native Clan updates

- [x] [serial] Select the native machine in Clan and build its exact generation. r[onix.britton-mac-pro.clan-update]
  - Built `/nix/store/qm3n3ig1l9rffbgvwbk511921bw18f9k-nixos-system-britton-mac-pro-26.11.20261106.4fe25e1` with the previously booted Asahi 7.3.4 kernel and Nix 2.35.6. Evaluated one root operator key, the original host key path, and no Clan vars generators for this machine.
- [x] [serial] Check the external hook registers the generation without replacing either loader or rescue entry. r[onix.britton-mac-pro.clan-update]
  - Rehearsed first registration, repeat registration, alternate slot, and rejection of changed m1n1 using copies of the verified boot files. GRUB validated the generated menus. The built switch command uses this hook; the actual ESP is verified separately after deployment.
- [x] [serial] Activate through Clan and verify the running system, GRUB default, and a fresh pinned SSH session. r[onix.britton-mac-pro.clan-update] r[onix.britton-mac-pro.access]
  - The live update succeeded over USB Ethernet. `system-2-link` and `/run/current-system` select the exact built closure, the installed GRUB default points to it, and the original recovery menu and bootloader files hash-match. A separate pinned SSH connection confirmed key-only access and a responding Nix daemon. No cold boot was performed.

## Tailscale peer

- [x] [serial] Activate the Mac-only Tailscale daemon without adding a fleet auth key. r[onix.britton-mac-pro.tailnet]
  - Clan switched to the verified Tailscale generation over USB Ethernet. The daemon was active and waiting for an interactive login; no Clan vars or shared auth key were added.
- [x] [serial] Complete operator login and verify pinned OpenSSH over the tailnet. r[onix.britton-mac-pro.tailnet]
  - The approved device reached `Running`. Fresh pinned key-only OpenSSH sessions over the tailnet reached both `system-3-link` and the subsequent `system-4-link`. Tailscale SSH, DNS, and route acceptance stayed off during enrollment.
- [ ] [serial] Recheck pinned OpenSSH to the USB Ethernet address through Aspen3 after enrollment. r[onix.britton-mac-pro.tailnet]
  - Pinned USB SSH worked before login. After enrollment the Mac retained its USB DHCP address and reached its gateway; the independent check could not reach the Aspen3 jump over Tailscale or Iroh.

## Default management route

- [x] [serial] Use pinned Tailscale OpenSSH for normal Clan SSH and deployment. Verify a connection with the controller pin and rejection without it. r[onix.britton-mac-pro.tailnet-management]
  - `clan ssh britton-mac-pro --host-key-check strict`, with no target override, reached `system-4-link` at `100.106.23.67` using the controller's durable SSH pin. With both known-host stores pointed to `/dev/null`, OpenSSH rejected the host key before authentication; the diagnostic, not the Clan wrapper's exit status, proved the rejection. No switch or reboot.
