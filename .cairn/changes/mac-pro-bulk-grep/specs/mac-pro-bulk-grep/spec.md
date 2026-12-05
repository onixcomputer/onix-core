## ADDED Requirements

### Requirement: Bounded explicit large-file search

r[onix.britton-mac-pro.bulk-grep] The Mac Pro MUST expose an opt-in three-worker, byte-exact search for a literal in explicit large regular-file inputs. It MUST return the qualified NUL-delimited path results, reject invalid inputs and scan failures without publishing search output, and meet the measured resource bounds without changing stock grep.

#### Scenario: Locate a marker in several large artifacts

- **GIVEN** stable, readable regular files and a single-line literal
- **WHEN** the operator invokes the bulk search command
- **THEN** it writes only matching pathnames separated by NUL after a successful scan
