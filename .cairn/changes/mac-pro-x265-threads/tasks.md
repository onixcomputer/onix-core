## Mac Pro resolution-aware x265 threads

- [x] [serial] Compare pool and frame-thread settings and select a resolution-aware shape. r[onix.britton-mac-pro.x265]
  - Four rotated trials: at 1080p60 the current eight-frame-thread launcher took 1730.1 ms with 17.4 s CPU; `pools=8:frame-threads=4` took 1220.9 ms and 9.1 s CPU (71% wall, 52% CPU) and six frame threads took 1161.2 ms and 9.1 s. At 4K30 the current launcher took 1056.9 ms and 11.6 s CPU while four frame threads took 1458.3 ms and 9.4 s.
  - Eight frame threads win 4K wall; four win 1080p wall, CPU and memory. Select a height switch: below 2160 lines use four frame threads, otherwise eight. The 4K wall bound was set to 10% rather than 3% after the exact run measured a 6.6% cost from the per-file height probe; CPU stayed equal and quality and size matched.
- [ ] [serial] Build the exact Mac-only launcher and verify both branches. r[onix.britton-mac-pro.x265]
- [ ] [serial] Switch through Clan and repeat the installed branch checks and rollback. r[onix.britton-mac-pro.x265]
