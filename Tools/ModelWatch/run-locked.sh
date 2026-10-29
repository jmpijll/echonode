#!/bin/bash
# All heavy experiments on the shared Mac use this same lock. Builds belong
# outside it. Each invocation releases the lock immediately when its run ends.
set -euo pipefail
while true; do
    bench_next=$(cat /tmp/echonode-heavy-bench.next 2>/dev/null || true)
    if [ -n "$bench_next" ] && [ "$bench_next" != nemotron-auto ]; then
        sleep 30
        continue
    fi
    if mkdir /tmp/echonode-heavy-bench.lock 2>/dev/null; then break; fi
    sleep 30
done
trap 'rm -rf /tmp/echonode-heavy-bench.lock' EXIT
echo nemotron-auto > /tmp/echonode-heavy-bench.lock/owner
python3 - <<'PY'
from pathlib import Path
Path('/tmp/echonode-heavy-bench.next').unlink(missing_ok=True)
PY
while true; do
    bench_load=$(sysctl -n vm.loadavg | awk '{print $2}')
    echo "$(date -u +%FT%TZ) one_minute_load=$bench_load"
    if awk -v load="$bench_load" 'BEGIN { exit !(load < 3.0) }'; then break; fi
    sleep 30
done
"$@"
echo "$(date -u +%FT%TZ) end_load=$(sysctl -n vm.loadavg)"
