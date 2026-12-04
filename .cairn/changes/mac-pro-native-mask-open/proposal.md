## Why

A 3×3 opening removes isolated bright specks from grayscale video masks. FFmpeg's generic erosion and dilation chain spends substantially more process CPU on this operation than its native morphology filter on the Mac Pro.

## What changes

Expose an opt-in graph using the installed native FFmpeg. Reuse a constant 3×3 square and budget four graph workers on one performance-core bank. Do not change GPU, FFmpeg or host defaults.
