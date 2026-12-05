# Design

## Decision

New `mac-pro-zip-artifact` shell application:
`exec pigzFast -K -6 -p 2 -c -- FILE` writing the ZIP to stdout, mirroring the
installed opts file. The distribution pigz and the opts file stay unchanged.

## Measured

Five rotations per fixture, `-K -6 -p 2`:

| fixture | stock pigz | pigzFast | size delta |
|---|---|---|---|
| 512 MiB text | 1.60 s / 3.47 s CPU | 0.774 s / 1.83 s CPU | +0.10% |
| 512 MiB text+random | 2.97 s / 6.14 s CPU | 2.09 s / 4.50 s CPU | +0.01% |

Members validated with Python's zipfile (CRC + digest) and the member name kept.

## Risks

- zlib-ng's Deflate bytes differ from zlib's; readers still decode standard ZIP.
- Output size growth is input-dependent; the gate compares against the installed
  preset on the same fixtures and stays within 1.2%.
