## Mac Pro background CPU placement

- [x] [serial] Qualify the efficiency CPU mask against unrestricted background placement. r[onix.britton-mac-pro.efficiency-slice]
  - On generation 21, all eight encodes returned the same SHA-256. Unrestricted timings were 1419, 1689, 1466, and 1450 ms; efficiency-only timings were 1124, 1067, 1176, and 1058 ms. The median fell from 1458 to 1095.5 ms (24.9%). All worker masks were checked and the transient services were stopped.
- [ ] [serial] Build the slice and verify unchanged boot and management inputs. r[onix.britton-mac-pro.efficiency-slice]
- [ ] [serial] Switch from main via Clan and qualify placement and encode parity on the active generation. r[onix.britton-mac-pro.efficiency-slice]
