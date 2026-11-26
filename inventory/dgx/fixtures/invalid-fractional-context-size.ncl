let fixture = import "valid-custom-model.ncl" in
let { DgxMachines, .. } = import "../contracts.ncl" in

(
  fixture
  & {
    machines.fixture-dgx.meshBackend.localModel.contextSize | force = 4096.5,
  }
) | DgxMachines
