## Operator use

```bash
sudo systemctl start mac-pro-mthp-128k.service
# Run the job that advises its dense anonymous mappings with MADV_HUGEPAGE.
sudo systemctl stop mac-pro-mthp-128k.service
```

The service is off by default. While active, its `madvise` setting is host-wide for newly faulted 128 KiB anonymous folios, not limited to the caller. Use it for jobs known to touch their advised sub-32 MiB mappings densely. In the sparse control, touching one base page per 2 MiB increased anonymous RSS from 2 to 16 MiB even at this smaller folio size. Stopping the service changes future fault policy; it does not split existing folios.

The unit requires the qualified 16 KiB base-page kernel with a 32 MiB PMD, the existing global `madvise` policy, and 128 KiB initially `never`. A runtime marker records ownership so a failed start can restore a write it made, and stopping does not override a different policy set in the meantime. The unit's mount namespace permits writes to the one sysfs setting.

## Qualification

Compare the stock policy and the exact candidate with 256 MiB split across sixteen aligned 16 MiB mappings. Require at least 40% lower median dense first-touch time and 10% lower total time including eight warm passes. Check actual per-size allocation counters, 2,048 minor faults rather than 16,384, and identical full-mapping digests. Check that the unhinted control still uses base pages, and quantify the sparse RSS cost. Verify start, stop, and readback on the built and installed units and restore the off state without changing other page-size policies or the prior EFI payload.
