#!/usr/bin/env bash
set -euo pipefail

if [[ "${1:-}" == "--focus" ]]; then
    addr="${2:-}"
    [[ -n "$addr" ]] && command -v hyprctl >/dev/null 2>&1 && hyprctl dispatch focuswindow "address:${addr}" >/dev/null 2>&1 || true
    exit 0
fi

my_uid="$(id -u)"
pids=()
for p in "$@"; do
    [[ "$p" =~ ^[0-9]+$ ]] || continue
    [[ -d "/proc/$p" ]] || continue
    owner="$(stat -c %u "/proc/$p" 2>/dev/null || echo -1)"
    [[ "$owner" == "$my_uid" ]] && pids+=("$p")
done

(( ${#pids[@]} == 0 )) && exit 0

kill -TERM "${pids[@]}" 2>/dev/null || true
sleep 0.4
still=()
for p in "${pids[@]}"; do
    kill -0 "$p" 2>/dev/null && still+=("$p")
done
(( ${#still[@]} > 0 )) && kill -KILL "${still[@]}" 2>/dev/null || true
exit 0
