let rules = import "../udev-rules.ncl" in
rules & { devices | force = [{ name = "Escaped glob", match_attr = "*CMSIS\\DAP*" }] }
