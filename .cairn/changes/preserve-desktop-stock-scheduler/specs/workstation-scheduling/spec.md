# Workstation Scheduling Specification Delta

## ADDED Requirements

### Requirement: Desktop uses the stock scheduler

r[onix.workstation_scheduling.desktop_stock] britton-desktop MUST keep the optional SCX scheduler disabled across Clan deployments and boots while the Ethernet interrupt scheduling warnings are being isolated. This override MUST NOT change scheduler selection on other machines.

#### Scenario: Updating the desktop

r[onix.workstation_scheduling.desktop_stock.update]
- GIVEN britton-desktop has returned to the stock scheduler during network diagnosis
- WHEN the current checkout is deployed with Clan
- THEN the activated configuration keeps SCX disabled
- AND actual router, internet, DNS, and HTTPS connectivity is checked after activation

#### Scenario: Preserving other hosts

r[onix.workstation_scheduling.desktop_stock.scope]
- GIVEN another machine uses the shared perf-tuning scheduler default
- WHEN the desktop override is evaluated
- THEN that machine retains its existing SCX selection
