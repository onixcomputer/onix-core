## Operator use

For a trusted standard padded Base64 stream, either unwrapped or LF-wrapped:

```bash
(set -o noclobber; /etc/mac-pro-fastbase64 -d < artifact.b64 > artifact.bin)
```

Require exit status zero before consuming the output; a failed decode may write a prefix. This exposes the explicit [simdutf 9.2.1 tool](https://github.com/simdutf/simdutf/tree/v9.2.1), not a GNU `base64` override or a general input validator. Use GNU `base64` for encoding and other CLI semantics: the upstream SIMD encoder adds a final newline even with wrapping disabled.

## Qualification

Decode the same stock-encoded Apple kernel image (unwrapped) and a reproducible 96 MiB fixture (76-column wrapping) from private tmpfs. Alternate six GNU and native legs per fixture on Avalanche CPU 16. Time stdin through stdout, including process startup and output writes. Require at least 25% less median elapsed and CPU time on both inputs, exact complete binary digests for every leg, and process peak RSS below the greater of 24 MiB and twice stock peak. Check empty and short/padded cases across buffer boundaries, both wrapping modes, and rejection of representative invalid alphabet and padding. Sample user cycles on the physical Avalanche PMU and require at least 100 samples with at least half attributed to the ARM64 decoder. Repeat using the exact built executable and after switch.
