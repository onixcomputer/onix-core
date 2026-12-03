## Operator use

Run `mac-pro-storage-health` as root on `britton-mac-pro`. The JSON separates `ext4_errors` for the mounted Linux `root_partition` from the controller-wide `smart` object. SMART `temperature` is in kelvin; `media_errors`, `num_err_log_entries`, `unsafe_shutdowns`, and `percent_used` are controller-reported counters or estimates. A zero ext4 counter is not an offline filesystem check, and a nonzero historical shutdown count does not by itself indicate current media failure.

## Device selection and rollout

Share the existing read-ahead unit's root PARTUUID and Apple driver checks. Require ext4, resolve the mounted root's parent namespace to its controller, and pass only that character device to the locked `nvme smart-log` reader. Bound the call; return nonzero on an unexpected root or an unreadable log. Do not substitute zeros for unavailable data.

Before activation, run the exact built command on the Mac and check controller identity, SMART fields, and ext4 count against the direct reads. Verify the same kernel, initrd, firmware, read-ahead service, and management inputs in the candidate. Switch from `main` through `onix-deploy` and verify the installed command, pinned SSH, and the previous boot slot without a reboot.
