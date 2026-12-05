## Why

`macsmc-hwmon` reports "No valid sensors found of any supported type" on the Mac Pro: sensor keys are described per machine in the device tree, and the J180d DTS has an empty `hwmon` node. Without a key list, Linux exposes no temperatures or fan speeds, and the earlier driver work deliberately refused to guess keys.

## What changes

This change records the discovery step only: a small out-of-tree module that enumerates the SMC key space and reads it, the exact build recipe that matches the running kernel, and the observed fan and temperature keys. The device-tree sensor map and its kernel build follow in this change once the labels are chosen.
