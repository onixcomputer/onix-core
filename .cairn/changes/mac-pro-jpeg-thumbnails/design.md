## Operator use

```bash
(set -o noclobber; mac-pro-jpeg-thumbnail camera.jpg > thumb.jpg)
```

The unprivileged command reads the first image from a local JPEG file and writes one JPEG to stdout. FFmpeg decodes at one quarter of the original width and height, then uses Lanczos to fit the decoded image inside 1024 × 1024 without upscaling. The command is intended for large camera JPEGs; images with a long edge under 4096 px can produce smaller previews than a full-resolution resize. Use the unmodified FFmpeg command when you need full-resolution pixels or precise dimensions on small inputs. A failed command may leave an incomplete destination; do not publish it before checking the exit status.

## Qualification

Compare the full-resolution FFmpeg pipeline with the exact launcher on deterministic 50.3 MP landscape and 48 MP portrait 4:2:0 JPEG fixtures. Both produce 1024 × 768 or 768 × 1024 as appropriate, using the same output encoder and quality controls. Compare four rotated trials per solo case and concurrent pair. Require at least 15% lower end-to-end latency for each solo case and 20% for the pair, at least 35% lower summed paired peak RSS, and at least 20% lower summed paired CPU time. Require SSIM ≥ 0.99 versus full-resolution output and size no more than 5% larger. Confirm the no-upscale behavior, local paths with spaces, invalid input failure, and unchanged boot and management settings through the Clan rollout.
