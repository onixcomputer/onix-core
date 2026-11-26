## Phase 1: Admit native hosts

- [x] [serial] Add the three concrete hosts to the Nickel/Clan registry with non-root deploy targets. r[onix.spark.native.inventory]
- [x] [serial] Import pinned spark-nixos modules and shared verified boot/cohort policy without a workstation-private source dependency. r[onix.spark.native.preservation]
- [x] [serial] Preserve each host's root UUID, fabric routing, model storage and operator access. r[onix.spark.native.access]

## Phase 2: Exercise the cutover

- [x] [serial] Evaluate and realize all three configurations, and review dry-activation effects against protected services. r[onix.spark.native.deployment]
- [x] [serial] Exercise the supported Clan deployment path without reboots or model/mentat restarts. The corrected deployment passes. Retain the first attempt's CDI dependency failure and existing-container restoration as failed-run evidence. r[onix.spark.native.deployment]
- [x] [serial] Verify running generations, protected processes, fabric peers, the 2200 MHz GPU ceiling, and real DeepSeek inference. r[onix.spark.native.serving]

## Phase 3: Retain bounded evidence

- [x] [serial] Update the existing operator documentation with repeatable native-host commands and explicit recovery/claim boundaries. r[onix.spark.native.deployment]
- [x] [serial] Validate the native Cairn change and gates with the observed evidence. r[onix.spark.native.serving]

## Phase 4: Owner-authorized persistent boot default

- [x] [serial] Set the normal spark-nixos entry as the persistent default on all three hosts after the owner's explicit request. Validate generated GRUB and recovery entries, preserve live processes without rebooting, prove real DeepSeek serving, and retain no-boot-test and manual-recovery boundaries. r[onix.spark.native.preservation]
