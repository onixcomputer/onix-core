let make_profile = import "../lattice-handler-profile.ncl" in
make_profile {
  host_uid = 974,
  socket_path = "/run/kiln-aspen-ci/internal/lattice.sock",
  maximum_connections = 1.5,
  workflow_revision = "b3:616b5d8beb00044accf14e88c3d71b487669535e6dbf54c02fc2c4929fbc3e4a",
}
