let Contracts = (import "../builder-target-contracts.ncl") ["aspen1"] in
{
  targets = [
    {
      name = "aspen1",
      speedFactor = 1.5,
      systems = ["x86_64-linux"],
      sshUser = "root",
      sshHost = "aspen1",
      maxJobs = 1.5,
      supportedFeatures = ["big-parallel"],
    },
  ],
} | Contracts.BuilderTargets
