## Why

Keyframe indexes and sparse previews do not need every picture decoded. The native dav1d build can skip non-key pictures inside the decoder instead of decoding them and discarding them in an FFmpeg filter.

## What changes

Provide the explicit AV1 keyframe input options on the Mac Pro. Do not modify normal playback, frame-accurate seeking, the existing FFmpeg builds, decoders, services, or hardware policy.
