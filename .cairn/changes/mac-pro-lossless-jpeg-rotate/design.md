## Operator use

Use for a new derivative from a trusted, quiescent JPEG whose edges are aligned to its JPEG block grid. The direction applies to encoded orientation, not the EXIF display orientation. Keep the source; the recipe preserves ICC but drops other extra markers such as EXIF and comments. Do not use it when that metadata must be retained.

```sh
if out=$(mktemp -d); then
  /etc/mac-pro-jpegtran -copy icc -perfect -rotate 90 -strict -nooverwrite \
    -outfile "$out/rotated.jpg" < 'input image.jpg'
fi
```

Use the derivative only after success. The strict transform refuses incomplete edge blocks instead of trimming or recompressing them, and does not replace existing output.

## Qualification

Use four alternating pairs for a 6000×4000 JPEG with 4:2:0 and a 4032×6048 JPEG with 4:4:4, both with sRGB ICC and a removable comment. Compare time and CPU against the installed FFmpeg decode, clockwise rotation and high-quality MJPEG encode, not against an equivalent lossless bitstream. Require 30% less median elapsed and CPU time, no increase in peak RSS, and at most 10% growth relative to the source JPEG. Verify swapped dimensions, correct direction with at least 45 dB luma PSNR against a decoded clockwise reference, byte-identical ICC, and reproducible output. Applying the inverse and comparing canonical JPEG encodings must recover the original quantized coefficients. Verify no overwrite and failure on an unaligned edge. Repeat with the installed command after Clan activation.
