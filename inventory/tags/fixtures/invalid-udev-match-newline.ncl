let rules = import "../udev-rules.ncl" in
rules & { devices | force = [{ name = "Multiline glob", match_attr = "*CMSIS\nDAP*" }] }
