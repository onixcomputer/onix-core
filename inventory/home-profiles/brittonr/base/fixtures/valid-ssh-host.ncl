let base = import "../ssh.ncl" in

base
& {
  hosts."fixture-ssh" = {
    hostname = "fixture.example.test",
    user = "fixture-user",
    addKeysToAgent = "ask",
    compression = false,
    forwardAgent = false,
  },
}
