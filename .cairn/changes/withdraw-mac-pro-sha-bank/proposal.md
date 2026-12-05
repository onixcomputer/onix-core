## Why

The SHA-256 bank pin met its staged gate but failed live requalification: three six-rotation samples on the installed host showed the unpinned and pinned presets indistinguishable in both wall time and CPU. The staged gain was scheduler placement luck, not a bank effect.

## Scope

Restore `mac-pro-sha256sum` to its previous unpinned four-worker form and remove the `--bank` option. Keep every other preset, launcher and system input unchanged.
