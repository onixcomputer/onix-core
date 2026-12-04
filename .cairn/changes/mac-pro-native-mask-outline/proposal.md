## Why

A grayscale mask outline is the difference between the local maximum and minimum. Splitting the video, running separate dilation and erosion passes, then subtracting their outputs uses substantially more CPU on the Mac Pro than FFmpeg's native morphology gradient.

## What changes

Expose an opt-in 3×3 grayscale outline graph with a four-worker invocation on one performance-core bank. Keep the mask opening and all FFmpeg, GPU and host defaults unchanged.
