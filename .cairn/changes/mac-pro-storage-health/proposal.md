## Why

The Mac Pro needed offline ext4 recovery after an earlier reboot. A storage controller health reading and the mounted filesystem's error counter answer different questions; neither was exposed together in the live system.

## What changes

Install one Mac-only command for operators to read NVMe SMART and the ext4 root error count. Do not install a service or timer, change device permissions, or run self-tests, trim, or filesystem repair.
