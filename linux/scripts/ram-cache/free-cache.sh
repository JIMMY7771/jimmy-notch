#!/usr/bin/env bash
set -euo pipefail
sync
if echo 3 | sudo -n tee /proc/sys/vm/drop_caches >/dev/null 2>&1; then
    exit 0
fi
if sudo -n sysctl -w vm.drop_caches=3 >/dev/null 2>&1; then
    exit 0
fi
exit 1
