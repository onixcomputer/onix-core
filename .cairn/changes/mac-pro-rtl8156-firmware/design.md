## Firmware and activation

Extend the existing Mac-only Realtek bundle with `rtl8156a-2.fw` and `rtl8156b-2.fw`, the exact `rtl_nic` paths declared by the running `r8152` module for RTL8156. Copy from the locked Nixpkgs firmware package; do not change the pin, deploy the full firmware set, or touch the existing `rtl8153b-2.fw`. Check that these are the only added firmware files and that the kernel and effective boot and network inputs are unchanged.

Switch through `onix-deploy` with the dock left connected. Verify the kernel firmware search path and the exact hashes of all three Realtek blobs. Verify a fresh pinned SSH connection and unchanged USB interface identity, carrier, and preferred route. Do not reprobe the live dock or change route priorities.

## Physical test

Install the spare on a native USB 3 port with its Ethernet cable disconnected at first. Leave the dock and its management cable in place. Verify the spare binds to `r8152` at SuperSpeed and check the kernel journal for the firmware load. Use a separate test link with no default gateway for bidirectional transfers and recheck the existing management path. Staging files proves readiness, not enumeration, firmware consumption, or 2.5GbE throughput.
