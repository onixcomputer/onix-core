# Design

## Decision

Default `jobs=16`; accept `[1-9]|1[0-6]` and update the usage text.

## Measured

- 16-page 1200x1600 PDF, three rotations, clamp in place: 8 jobs 1175 ms, 12 jobs 1145 ms, 16 jobs 589 ms; page PNG bytes identical.
- 16 pages on 16 performance cores: one pipeline per page is mostly serial, so
  sixteen pipelines fill the cores; above sixteen would spill to E-cores.

## Risks

- Single-page PDFs unchanged; more jobs than pages is harmless.
- Memory: each pnmtopng holds about 20 MB for a 23622-pixel row; 16 jobs stays
  under a gigabyte.
