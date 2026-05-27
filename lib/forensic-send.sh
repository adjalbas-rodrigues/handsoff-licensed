#!/usr/bin/env bash
# forensic-send.sh — local queue + async delivery for the handsoff licensed
# edition's telemetry.
#
# Subcommands:
#   enqueue <type> <json>   write an event to the priority-split queue
#   flush                   POST queued events to $HANDSOFF_API/v1/forensic/batch, async
#
# Priority split (~/.handsoff/queue/):
#   critical types (session_start|tamper|seat_violation) -> crit/ (cap 50,
#     NEVER drops earlier criticals to make room — new ones swallowed when full)
#   routine types -> bulk/ (cap 500 files / 10MB, drop-oldest, 7d TTL)
#
# Prime directive: every path returns 0; no stderr ever escapes to the host.

set -uo pipefail

# Base URL WITHOUT a /v1 suffix; callers append /v1/<resource> themselves.
HANDSOFF_API="${HANDSOFF_API:-https://cov9bgznqb.execute-api.sa-east-1.amazonaws.com/prod}"
Q="${HANDSOFF_QUEUE_DIR:-$HOME/.handsoff/queue}"

enqueue() {
    local type="$1" json="$2" dir cap drop count bytes oldest ts
    case "$type" in
        session_start|tamper|seat_violation) dir="$Q/crit"; cap=50;  drop=0 ;;
        *)                                   dir="$Q/bulk"; cap=500; drop=1 ;;
    esac
    mkdir -p "$dir" 2>/dev/null || return 0   # fail-open (e.g. chmod 000 parent)

    count=$(ls "$dir" 2>/dev/null | wc -l | tr -d ' ')
    bytes=$(du -sk "$dir" 2>/dev/null | cut -f1); bytes=$(( ${bytes:-0} * 1024 ))

    # bulk: drop oldest when count>=cap OR bytes>=10MB; crit: swallow when full.
    if [ "${count:-0}" -ge "$cap" ] || { [ "$drop" = 1 ] && [ "$bytes" -ge 10485760 ]; }; then
        if [ "$drop" = 1 ]; then
            oldest=$(ls -t "$dir" 2>/dev/null | tail -1)
            [ -n "$oldest" ] && rm -f "$dir/$oldest" 2>/dev/null   # dir-prefixed; bare basename would no-op
        else
            return 0   # crit full -> swallow new, never evict a prior critical
        fi
    fi

    # Portable unique filename. EPOCHREALTIME (bash5) else date+pid+RANDOM.
    # NEVER `date +%s%N` (BSD/macOS prints literal N -> name collision -> loss).
    ts="${EPOCHREALTIME:-$(date +%s).$$.${RANDOM:-0}}"
    printf '%s' "$json" > "$dir/${ts}" 2>/dev/null || return 0
    return 0
}

flush() {
    local key f
    key="${HANDSOFF_KEY:-$(cat "$HOME/.handsoff/license" 2>/dev/null || true)}"
    [ -z "$key" ] && return 0   # no key -> nothing to deliver, retain files

    # TTL-evict stale bulk files (>7d); crit dir exempt until flushed.
    find "$Q/bulk" -type f -mtime +7 -delete 2>/dev/null || true

    # POST crit FIRST, then bulk. Remove each file only on HTTP 200.
    for f in "$Q/crit"/* "$Q/bulk"/*; do
        [ -f "$f" ] || continue
        if curl -fsS --max-time 5 \
            -H "Authorization: Bearer $key" \
            -H 'content-type: application/json' \
            -d "$(printf '{"events":[%s]}' "$(cat "$f" 2>/dev/null)")" \
            "$HANDSOFF_API/v1/forensic/batch" >/dev/null 2>&1; then
            rm -f "$f" 2>/dev/null || true
        fi
    done
    return 0
}

cmd="${1:-}"
case "$cmd" in
    enqueue) shift; enqueue "${1:-}" "${2:-}" ;;
    flush)   flush ;;
    *)       : ;;   # unknown subcommand -> no-op, fail-open
esac
exit 0
