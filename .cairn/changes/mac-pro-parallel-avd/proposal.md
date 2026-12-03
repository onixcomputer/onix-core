## Why

Two default VA-API processes on the M2 Ultra Mac Pro both select the first physical Apple video decoder. Give concurrent callers a way to use both decoders without changing single-job behavior.

## What changes

Declare two opt-in systemd slices. Each limits its jobs to the existing DRM render node and one complete media-control and video-device pair identified by platform path. Authorized jobs choose one slice per stream.

## Impact

No boot-time media jobs, permission grants, new device links, driver changes, or automatic reassignment of existing FFmpeg callers. The measured gain is for two concurrent VP9 Profile 0 decodes, not an increase in the throughput of one stream.
