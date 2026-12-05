## MODIFIED Requirements

### Requirement: Parallel gzip restore

r[onix.britton-mac-pro.parallel-gzip-restore] The Mac Pro MUST expose an opt-in launcher that restores a GNU gzip stream with rapidgzip's verified decoder and a bounded worker count. It MUST default to four workers and MUST accept `--jobs 1..8`. It MUST reproduce the source bytes for any supported count, refuse unknown flags, invalid counts and unreadable files, and leave stock `gzip` and the single-threaded decoder unchanged.

#### Scenario: Restore a large archive quickly

- **GIVEN** a readable gzip file
- **WHEN** the operator runs `mac-pro-gunzip-parallel --jobs 8 FILE.gz > restored`
- **THEN** the identical decoded stream appears at the qualified eight-worker savings
