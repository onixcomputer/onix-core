## Operator use

```bash
/etc/mac-pro-json-batch report.jq ./export/*.json > report.ndjson
```

Pass a readable jq program file and one or more readable regular JSON documents. The program runs independently on each document and the compact (`-c`) results are written in input order. Spell a file named `-` as `./-`; stdin is not read. Publishing happens only after all three lanes succeed, so a bad document or invalid program exits nonzero without partial records.

Documents are split into three contiguous lanes on CPUs 4–11. A filter that counts across documents, uses `input`/`inputs` to read further documents, or inspects `input_filename` behaves per lane, not globally; keep such filters on stock `jq`. The measured gain applies to many independent documents with per-document work, not to one large stream or to trivial filters dominated by startup.

## Qualification

Compare a single stock `jq -c -f PROGRAM -- FILE...`, one lane, and two through six contiguous lanes on two layouts: 72 documents of 3,600 items and 40 documents of 7,200 items. Rotate six repetitions, require byte-identical ordered output, peak RSS at most 256 MiB, and at least 30% lower median elapsed with at most 12% extra median CPU and a worst run at least 15% below stock. Choose the smallest passing lane count. Repeat with the exact staged and installed command, exercise program, input and JSON failures without partial output, and preserve the previous EFI slot through the gated Clan switch.
