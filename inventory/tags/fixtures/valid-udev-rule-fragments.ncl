let rules = import "../udev-rules.ncl" in
rules
& {
  devices | force = [
    { name = "Product glob with spaces", match_attr = "*CMSIS-DAP? [v2]*" },
    { name = "USB serial", vendor = "2207", subsystem = "usb-serial" },
  ],
}
