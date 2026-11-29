let base = import "../xdg.ncl" in

base
& {
  mimeApps | force = {
    web = { "text/html" = ["librewolf.desktop"] },
    documents = { "text/html" = ["org.gnome.Evince.desktop"] },
  },
}
