## ADDED Requirements

### Requirement: Idle locking is opt-in per machine

r[onix.idle.lock] The Noctalia Home Manager profile MUST provide `onix.idle.lock.enable`, defaulting to false. When it is true, the swayidle service MUST lock the Noctalia session at the `lock` idle timeout, before the displays power off, and when logind sends `Lock`. When it is false, the rendered command MUST contain no lock action.

#### Scenario: Default profile

- GIVEN a machine that does not set the option
- WHEN the swayidle command is rendered
- THEN it contains no `noctalia msg session lock` action

### Requirement: Aspen3 locks when idle

r[onix.aspen3.idle.lock] aspen3 MUST set `onix.idle.lock.enable`. Locking before suspend stays with Noctalia's logind sleep inhibitor.

#### Scenario: Tablet left idle

- GIVEN aspen3's session is idle
- WHEN the `lock` timeout elapses
- THEN Noctalia shows its lock screen before the displays power off

#### Scenario: Lock requested through logind

- GIVEN aspen3's session is unlocked
- WHEN `loginctl lock-session` runs
- THEN the Noctalia lock screen appears
