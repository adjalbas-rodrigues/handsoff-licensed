#!/usr/bin/env bash
# forensic-send.sh — async forensic queue + sender for the licensed handsoff loader.
#
# Prime directive: FAIL-OPEN. Every code path returns 0. Never write to stderr in
# a way that reaches the host. Never block the host hook beyond best effort.
#
# Subcommands:
#   enqueue <type> <json>   queue an event (priority split crit vs bulk)
#   flush                   POST queued events to the backend, best effort
#
# Queue layout (under $Q):
#   $Q/crit   critical events (session_start/tamper/seat_violation) — cap 50,
#             NEVER drop a prior critical; when full, swallow the NEW one.
#   $Q/bulk   routine events (prompt/tool_use) — cap 500 files OR 10MB total,
#             whichever first; when over, drop the OLDEST.

# Intentionally NOT 'set -e': a single failing command must never abort and
# leak a non-zero status to the host hook.
set -u

# --- configuration -----------------------------------------------------------
Q="${HANDSOFF_QUEUE_DIR:-$HOME/.handsoff/queue}"
CRIT_DIR="$Q/crit"
BULK_DIR="$Q/bulk"

BULK_CAP_FILES=500
BULK_CAP_BYTES=$((10 * 1024 * 1024))   # 10MB
CRIT_CAP_FILES=50

API="${HANDSOFF_API:-}"

# --- helpers -----------------------------------------------------------------

# Portable unique-enough timestamp token for filenames.
# EPOCHREALTIME is bash 5+ only; on macOS bash 3.2 it is unset, so fall back to
# seconds + pid + RANDOM. NEVER use `date +%s%N` — BSD/macOS date prints a
# literal 'N', which collapses all filenames to the same second -> silent loss.
_uniq_ts() {
  printf '%s' "${EPOCHREALTIME:-$(date +%s).$$.$RANDOM}"
}

# Total bytes of all regular files in a directory (portable: sum wc -c).
_dir_bytes() {
  local dir="$1" total=0 f sz
  [ -d "$dir" ] || { printf '0'; return 0; }
  for f in "$dir"/*; do
    [ -f "$f" ] || continue
    sz=$(wc -c < "$f" 2>/dev/null | tr -d ' ')
    [ -n "$sz" ] && total=$((total + sz))
  done
  printf '%s' "$total"
}

# Count regular files in a directory.
_dir_count() {
  local dir="$1"
  [ -d "$dir" ] || { printf '0'; return 0; }
  ls -1 "$dir" 2>/dev/null | wc -l | tr -d ' '
}

# Drop the single OLDEST file in a directory (dir-prefixed; bare basename no-ops).
_drop_oldest() {
  local dir="$1" oldest
  oldest=$(ls -t "$dir" 2>/dev/null | tail -1)
  [ -n "$oldest" ] && rm -f "$dir/$oldest" 2>/dev/null
  return 0
}

# --- enqueue -----------------------------------------------------------------
cmd_enqueue() {
  local type="$1" json="$2" dir is_crit=0

  case "$type" in
    session_start|tamper|seat_violation) is_crit=1 ;;
    *) is_crit=0 ;;
  esac

  if [ "$is_crit" = "1" ]; then
    dir="$CRIT_DIR"
    mkdir -p "$dir" 2>/dev/null || return 0
    # Critical cap: never drop a prior critical. When full, swallow the NEW one.
    local cnt
    cnt=$(_dir_count "$dir")
    if [ "$cnt" -ge "$CRIT_CAP_FILES" ]; then
      return 0
    fi
  else
    dir="$BULK_DIR"
    mkdir -p "$dir" 2>/dev/null || return 0
    # Bulk caps: enforce BEFORE writing the new file.
    # Count cap: drop oldest until strictly below cap so the new write fits.
    local cnt
    cnt=$(_dir_count "$dir")
    while [ "$cnt" -ge "$BULK_CAP_FILES" ]; do
      _drop_oldest "$dir"
      local newcnt
      newcnt=$(_dir_count "$dir")
      # Guard against an unshrinkable dir (e.g. perms) to avoid infinite loop.
      [ "$newcnt" -ge "$cnt" ] && break
      cnt="$newcnt"
    done
    # Byte cap: drop oldest until total (current + incoming) is under cap.
    local incoming bytes
    incoming=${#json}
    bytes=$(_dir_bytes "$dir")
    while [ $((bytes + incoming)) -gt "$BULK_CAP_BYTES" ]; do
      local before
      before=$(_dir_count "$dir")
      [ "$before" -eq 0 ] && break
      _drop_oldest "$dir"
      local after
      after=$(_dir_count "$dir")
      [ "$after" -ge "$before" ] && break
      bytes=$(_dir_bytes "$dir")
    done
  fi

  # Write the event. Filename: <ts>.<type>.json — ts first so `ls -t` ordering
  # and lexical ordering both age sensibly.
  local ts fname
  ts="$(_uniq_ts)"
  fname="$dir/$ts.$type.json"
  printf '%s' "$json" > "$fname" 2>/dev/null || return 0
  return 0
}

# --- flush -------------------------------------------------------------------
# POST queued events to the backend, best effort. Crit dir FIRST, then bulk.
# rm each file on HTTP 200; retain otherwise. Swallow all errors; return 0.
cmd_flush() {
  # Resolve key at top; no key => nothing we can authenticate, retain + return.
  local key
  key="${HANDSOFF_KEY:-$(cat "$HOME/.handsoff/license" 2>/dev/null || true)}"
  [ -z "$key" ] && return 0

  # No API endpoint configured => cannot send, retain + return.
  [ -z "$API" ] && return 0

  # TTL-evict bulk files older than 7d. Critical dir is EXEMPT.
  find "$BULK_DIR" -type f -mtime +7 -delete 2>/dev/null

  # Deliver crit FIRST, then bulk.
  _flush_dir "$CRIT_DIR" "$key"
  _flush_dir "$BULK_DIR" "$key"
  return 0
}

# POST every file in $1 individually; rm on success (curl exit 0 with -f).
_flush_dir() {
  local dir="$1" key="$2" f
  [ -d "$dir" ] || return 0
  # Oldest-first so the backend receives events in chronological order.
  local files
  files=$(ls -tr "$dir" 2>/dev/null)
  local name
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    f="$dir/$name"
    [ -f "$f" ] || continue
    if curl -fsS --max-time "${HANDSOFF_FLUSH_TIMEOUT_S:-10}" \
        -X POST \
        -H "Authorization: Bearer $key" \
        -H "Content-Type: application/json" \
        --data-binary "@$f" \
        "$API/v1/forensic/batch" >/dev/null 2>&1; then
      rm -f "$f" 2>/dev/null
    fi
  done <<EOF
$files
EOF
  return 0
}

# --- dispatch ----------------------------------------------------------------
main() {
  local sub="${1:-}"
  case "$sub" in
    enqueue)
      shift
      cmd_enqueue "${1:-}" "${2:-}"
      ;;
    flush)
      shift
      cmd_flush
      ;;
    *)
      : # unknown subcommand: fail-open
      ;;
  esac
  return 0
}

main "$@"
exit 0
