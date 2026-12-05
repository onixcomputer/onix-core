# Revert the inert APST boot parameter

## Why

Generation 177 added `nvme_core.default_ps_max_latency_us=0`. After the
approved reboot the parameter was active (`/proc/cmdline`, module value 0), yet
the 64 KiB O_DIRECT read after 150 ms without IO still cost 877-902 us, against
166-173 us back-to-back and ~892 us before the change. A busy-wait arm
(866-877 us) shows the penalty is not CPU idle; it is device- or
driver-managed and unaffected by APST. The parameter buys nothing and should
not persist.

## What Changes

- Remove the `boot.kernelParams` entry. The next boot returns to the previous
  command line; the running kernel's inert parameter needs no immediate reboot.

## Impact

- Affected specs: `mac-pro-apst-revert` (REMOVED `onix.britton-mac-pro.apst-off`)
- Affected code: `machines/britton-mac-pro/configuration.nix`
