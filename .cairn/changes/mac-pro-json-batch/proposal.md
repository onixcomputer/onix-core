## Why

Reporting filters over many independent JSON documents run one `jq` process at a time. On the Mac Pro, splitting an ordered file list into a few contiguous lanes on one performance bank cuts elapsed time while adding only modest scheduling and startup CPU.

## Scope

Add one opt-in Mac-only reporter. Keep stock `jq`, recursive tools, CPU defaults, boot and management unchanged. Filters that depend on cross-document `input`/`inputs` state are out of scope.
