## Phase 1: Configuration

- [x] [serial] Enable the upstream earwig module on britton-desktop with aspen3's settings, build it, and check the package, model, user unit, config file and rendered Niri bindings. r[onix.britton_desktop.earwig.session] r[onix.aspen3.earwig.session]

## Phase 2: Deploy

- [x] [serial] Deploy britton-desktop and start the earwig user service; check the model and backend it loaded and `earwig status`. With no graphical session on britton-desktop, stop it again so it starts with the next niri login. r[onix.britton_desktop.earwig.session]
- [x] [serial] Start the earwig user service in aspen3's running session and check that it loaded the default model. r[onix.aspen3.earwig.session]

## Phase 3: Close out

- [x] [serial] Record evidence, run Cairn gates and validation, merge the requirements and archive this change. r[onix.britton_desktop.earwig.session]
