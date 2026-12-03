## Operator use

For a trusted lossless WebP still, decode to uncompressed 8-bit RGBA PAM in a fresh directory:

```sh
out=$(mktemp -d) &&
  /etc/mac-pro-dwebp -quiet ./input.webp -pam -o "$out/image.pam" &&
  printf '%s\n' "$out/image.pam"
```

Use a fresh output path: the native CLI can overwrite. PAM preserves the encoded RGBA samples, not the source container's metadata or hidden RGB that was already discarded during encoding. Animation is not supported. The decoder is already in the signed package used by `/etc/mac-pro-cwebp`; no new system-profile command or runtime process is needed.

## Qualification

Run alternating raw PAM decodes of seeded 1920×1080 and 3840×2160 lossless stills on CPUs 16–19, on the same AArch64 host with private tmpfs. Compare native libwebp and single-worker FFmpeg reading identical input; retain the native `-noasm` control to distinguish pipeline savings from any observable assembly-dispatch effect. Include startup and PAM output but exclude fixture generation and verification from timing. On both fixtures require at least 25% less median elapsed and process CPU time than FFmpeg, peak RSS no more than 110% of FFmpeg, and exact geometry, alpha, and RGBA bytes for every decode. Repeat eight alternating runs per arm with the exact built link and after Clan activation.
