## Why

The four-frame-thread pool for sources below 1440 lines was tuned before the uclamp floor existed, when the bank ran at low clock and metadata overhead dominated. With the 1024 floor, eight frame threads win at every height: 26% faster at 1080p8, 21% at 1080p10, 25% at 1200p, and unchanged at 1440p and 4K. The height probe and its error path become dead weight.

## What Changes

- Remove the height probe and the four-frame-thread branch from `mac-pro-x265` and `mac-pro-x265-pair`; both always use eight frame threads.
- The launchers no longer fail on unreadable height metadata because they no longer read it; every other validation stays.

## Impact

- Affected specs: banked HEVC Main render and paired HEVC renders.
- Small-frame renders gain 20-26%; 1440p and 4K are unchanged.
