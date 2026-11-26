let rules = import "../udev-rules.ncl" in
rules & { devices | force = [{ name = "Multiline subsystem", vendor = "2207", subsystem = "usb\nserial" }] }
