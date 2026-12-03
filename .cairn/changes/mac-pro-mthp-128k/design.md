## Disposition

Rejected for rollout. The 128 KiB policy stays `never` and the optional service is removed. Its measured first-touch gains did not consistently carry through the complete workload on the active host.

## Trial design

The candidate made 128 KiB folios available only to advised anonymous mappings, without changing the 16 KiB base page policy, the 32 MiB PMD policy, or tmpfs. The control applied host-wide while active. Even at 128 KiB, touching one base page per 2 MiB raised sparse anonymous RSS from 2 to 16 MiB.

The unit used one writable sysfs path and a runtime ownership marker. A staged stop restored `never` after the unit's own write, preserved an intervening `inherit` setting, and refused a start from that different policy.

## Qualification

Compare the stock policy and the exact candidate with 256 MiB split across sixteen aligned 16 MiB mappings. Require at least 40% lower median dense first-touch time and 10% lower total time including eight warm passes. Check actual per-size allocation counters, 2,048 minor faults rather than 16,384, and identical full-mapping digests. Check that the unhinted control still uses base pages, and quantify the sparse RSS cost. Verify start, stop, and readback on the built and installed units and restore the off state without changing other page-size policies or the prior EFI payload.
