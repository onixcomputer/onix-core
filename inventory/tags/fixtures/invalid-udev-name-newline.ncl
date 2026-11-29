let rules = import "../udev-rules.ncl" in
rules & { devices | force = [{ name = "One rule\nAnother rule", vendor = "0483" }] }
