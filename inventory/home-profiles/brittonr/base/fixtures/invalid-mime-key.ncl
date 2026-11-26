let base = import "../xdg.ncl" in

base
& {
  mimeApps | force = {
    web = {
      "not a MIME type" = ["librewolf.desktop"],
    },
  },
}
