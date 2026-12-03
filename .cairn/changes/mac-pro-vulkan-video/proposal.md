## Why

The Mac Pro's AVD exports 8-bit VP9 decode output as linear NV12 DMA-BUFs. With the pinned Honeykrisp driver the two-step FFmpeg import succeeds, but Vulkan reads luma bytes as chroma. A successful import therefore does not imply usable video.

## What changes

Backport Mesa [!46959](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/46959) to the Mac Pro's existing graphics package. Keep the rest of the Mesa source and build options, the Asahi kernel and VA-API backend, and the installed FFmpeg unchanged. Import remains opt-in; no new package defaults, running services, or device permissions are required.

## Impact

An authorized caller can pass decoded NV12 frames to the Apple GPU without an intermediate CPU download/upload. Application compatibility and filter performance still depend on the graph used. Retain the prior boot slot and remove the local backport when the Mesa pin includes the fix.
