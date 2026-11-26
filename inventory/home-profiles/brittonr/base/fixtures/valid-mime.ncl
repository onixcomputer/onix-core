let base = import "../xdg.ncl" in

base
& {
  mimeApps | force = {
    images = {
      "image/png" = ["org.gnome.gThumb.desktop"],
      "image/svg+xml" = ["org.gnome.gThumb.desktop"],
    },
    web = {
      "x-scheme-handler/https" = ["librewolf.desktop"],
    },
  },
}
