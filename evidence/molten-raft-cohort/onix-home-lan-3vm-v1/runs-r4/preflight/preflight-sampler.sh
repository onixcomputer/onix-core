#!/usr/bin/env bash
# Informal soak pre-flight at Aspen R4: every 30 s, one `systemctl show` sample of the coordination
# and node units per member plus the coordination redb size, appended as JSON lines. Not campaign
# evidence; it only shows restarts and growth before the R5 soak. Stops at the stop file.
set -u
out=/home/brittonr/.local/state/molten-r4/preflight/samples.jsonl
stop=/home/brittonr/.local/state/molten-r4/preflight/stop
mkdir -p "$(dirname "$out")"
props=MainPID,NRestarts,ActiveState,MemoryCurrent,MemoryPeak,TasksCurrent,CPUUsageNSec
while [ ! -e "$stop" ]; do
  for g in 172.16.0.21 172.16.1.21 172.16.2.21; do
    line=$(ssh -o BatchMode=yes -o ConnectTimeout=5 "root@$g" "
      c=\$(systemctl show molten-coordination -p $props | tr '\n' ' ')
      n=\$(systemctl show molten -p MainPID,NRestarts,ActiveState | tr '\n' ' ')
      r=\$(stat -c %s /var/lib/molten/ledger/coordination/fabric-durability.redb 2>/dev/null || echo 0)
      echo \"\$c|\$n|\$r\"" 2>/dev/null)
    jq -nc --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg host "$g" --arg raw "$line" '{at: $at, host: $host, raw: $raw}' >> "$out"
  done
  sleep 30
done
