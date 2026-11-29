let rules = import "../udev-rules.ncl" in
rules & { devices | force = [{ name = "Quoted glob", match_attr = "*CMSIS\"DAP*" }] }
