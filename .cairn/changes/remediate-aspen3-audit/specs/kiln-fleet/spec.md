## ADDED Requirements

### Requirement: The pressure probe queries NVIDIA GPUs only when one exists

r[onix.kiln_fleet.pressure_probe.gpu_presence] The coordinator's resource pressure probe MUST run `nvidia-smi` on a target only when the command exists and the target exposes a PCI function with vendor `0x10de`. It MUST NOT open the NVIDIA driver on a host whose driver is installed for a detachable GPU that is absent.

#### Scenario: Driver installed, GPU absent

- GIVEN aspen3 without its USB4 GPU, where `nvidia-smi` exists and no PCI vendor file reads `0x10de`
- WHEN the coordinator probes aspen3
- THEN the probe prints an empty GPU section
- AND the kernel logs no `NVRM: No NVIDIA GPU found.` line

#### Scenario: GPU present

- GIVEN a DGX Spark with an NVIDIA PCI function
- WHEN the coordinator probes it
- THEN the GPU section reports utilisation and memory from `nvidia-smi`
