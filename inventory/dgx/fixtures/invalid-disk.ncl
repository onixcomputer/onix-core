let fixture = import "valid.ncl" in
let { DgxMachines, .. } = import "../contracts.ncl" in

(
  fixture
  & {
    machines.fixture-dgx.diskById | force = "/dev/nvme0n1",
  }
) | DgxMachines
