## Operator use

```sh
flac -8 --verify --threads=2 -o archive.flac -- input.wav
```

Create a new output file. Do not pass `--force` to overwrite one or `--delete-input-file` to remove the source. The encoder keeps the stock FLAC format, including an embedded PCM MD5 when writing a regular file. Two workers are the smallest tested budget that met the throughput and resource requirements. The opt-in thread count does not affect other encodes or commands.

## Qualification

Compare the native encoder with one, two and four workers at `-8 --verify`. Encode deterministic two-minute 24-bit/96 kHz stereo and 16-bit/48 kHz 5.1 PCM fixtures to tmpfs in four rotated trials. Require at least 25% lower median wall time on each fixture, no more than 1% output growth, no more than 1.45 times the total encoder CPU time, and peak encoder RSS below 256 MiB. Independently decode every output and compare its PCM SHA-256, STREAMINFO MD5, sample rate, bit depth, channel count and sample count to the source. Verify that an existing destination is not overwritten. Repeat on the exact package and after Clan activation.
