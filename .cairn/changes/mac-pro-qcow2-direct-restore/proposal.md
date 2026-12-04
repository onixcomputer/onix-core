## Why

Restoring a sparse QCOW2 archive to the internal NVMe with ordinary buffered writes leaves nearly all written data in the page cache. QEMU's direct destination mode can preserve those sparse restores while keeping more cache available for other work.

## What changes

Add an opt-in option file for the existing native QEMU tool. Keep the source cache and eight conversion coroutines, change only destination I/O mode, and leave the archiving preset, default commands, filesystem, device queue, and services unchanged.
