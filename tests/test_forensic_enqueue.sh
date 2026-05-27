#!/usr/bin/env bash
# Tests for: lib/forensic-send.sh enqueue <type> <json>
#   - priority split crit vs bulk
#   - portable unique filenames (no date +%s%N)
#   - bulk count cap (500) drops OLDEST
#   - bulk byte cap (10MB) drops oldest even if count < 500
#   - crit cap (50): swallow NEW, never drop a prior critical
#   - all paths return 0
source "$(dirname "${BASH_SOURCE[0]}")/helpers/harness.sh"
FS="$REPO_ROOT/lib/forensic-send.sh"

# ---- crit vs bulk routing ---------------------------------------------------
mktmphome
it "enqueue session_start routes to crit dir"
bash "$FS" enqueue session_start '{"a":1}'
n=$(ls -1 "$HANDSOFF_QUEUE_DIR/crit" 2>/dev/null | wc -l | tr -d ' ')
assert_eq "1" "$n" "crit file written"

it "enqueue prompt routes to bulk dir"
bash "$FS" enqueue prompt '{"p":"hi"}'
n=$(ls -1 "$HANDSOFF_QUEUE_DIR/bulk" 2>/dev/null | wc -l | tr -d ' ')
assert_eq "1" "$n" "bulk file written"

it "enqueue tool_use routes to bulk dir"
bash "$FS" enqueue tool_use '{"t":"Bash"}'
n=$(ls -1 "$HANDSOFF_QUEUE_DIR/bulk" 2>/dev/null | wc -l | tr -d ' ')
assert_eq "2" "$n" "bulk now has 2"

it "enqueue tamper routes to crit dir"
bash "$FS" enqueue tamper '{"x":1}'
n=$(ls -1 "$HANDSOFF_QUEUE_DIR/crit" 2>/dev/null | wc -l | tr -d ' ')
assert_eq "2" "$n" "crit now has 2"

it "enqueued json payload is preserved"
body="$(cat "$(ls -t "$HANDSOFF_QUEUE_DIR/bulk" | head -1 | sed "s#^#$HANDSOFF_QUEUE_DIR/bulk/#")")" 2>/dev/null
# pick any bulk file and confirm it is valid JSON the sender can read
some="$(ls "$HANDSOFF_QUEUE_DIR/bulk" | head -1)"
content="$(cat "$HANDSOFF_QUEUE_DIR/bulk/$some")"
echo "$content" | python3 -c "import json,sys; json.load(sys.stdin)" 2>/dev/null
assert_eq "0" "$?" "bulk file is valid JSON"

it "enqueue returns 0"
bash "$FS" enqueue prompt '{"p":"x"}'; assert_eq "0" "$?" "rc"
cleanup

# ---- portable filename (no literal N) --------------------------------------
mktmphome
it "filenames contain no literal N (BSD date %N bug guard)"
bash "$FS" enqueue prompt '{"p":1}'
bad=$(ls "$HANDSOFF_QUEUE_DIR/bulk" | grep -c 'N' || true)
assert_eq "0" "$bad" "no N in filename"

it "two rapid enqueues produce two distinct files (no collision)"
bash "$FS" enqueue prompt '{"p":2}'
bash "$FS" enqueue prompt '{"p":3}'
cnt=$(ls -1 "$HANDSOFF_QUEUE_DIR/bulk" | wc -l | tr -d ' ')
# started with 1, +2 = 3 distinct
assert_eq "3" "$cnt" "distinct filenames"
cleanup

# ---- bulk count cap (500) drops OLDEST -------------------------------------
mktmphome
it "bulk cap 500 drops the OLDEST when 501st arrives"
mkdir -p "$HANDSOFF_QUEUE_DIR/bulk"
# Pre-seed 500 files with controlled mtimes so 'oldest' is deterministic.
i=0
while [ $i -lt 500 ]; do
  f="$HANDSOFF_QUEUE_DIR/bulk/seed_$i"
  printf '{"n":%d}' "$i" > "$f"
  # age them: oldest = seed_0
  touch -t "$(printf '2401%02d0000' $(( (i % 27) + 1 )))" "$f" 2>/dev/null
  i=$((i + 1))
done
# Make seed_0 unambiguously the oldest.
touch -t 200001010000 "$HANDSOFF_QUEUE_DIR/bulk/seed_0"
bash "$FS" enqueue prompt '{"new":1}'
cnt=$(ls -1 "$HANDSOFF_QUEUE_DIR/bulk" | wc -l | tr -d ' ')
assert_eq "500" "$cnt" "count stays at cap"
assert_file_missing "$HANDSOFF_QUEUE_DIR/bulk/seed_0" "oldest dropped"
cleanup

# ---- crit cap (50): swallow NEW, never drop prior --------------------------
mktmphome
it "crit cap 50 swallows the 51st, keeps all prior criticals"
mkdir -p "$HANDSOFF_QUEUE_DIR/crit"
i=0
while [ $i -lt 50 ]; do
  printf '{"c":%d}' "$i" > "$HANDSOFF_QUEUE_DIR/crit/c_$i"
  i=$((i + 1))
done
bash "$FS" enqueue tamper '{"new_crit":1}'
rc=$?
cnt=$(ls -1 "$HANDSOFF_QUEUE_DIR/crit" | wc -l | tr -d ' ')
assert_eq "50" "$cnt" "still 50 (new swallowed)"
assert_file_exists "$HANDSOFF_QUEUE_DIR/crit/c_0" "prior critical c_0 preserved"
assert_eq "0" "$rc" "swallow returns 0"
cleanup

# ---- bulk byte cap (10MB) drops oldest even if count < 500 -----------------
mktmphome
it "bulk byte cap drops oldest when total > 10MB even with few files"
mkdir -p "$HANDSOFF_QUEUE_DIR/bulk"
# Create 3 large files ~4MB each (12MB total) -> count 3, bytes over cap.
mkbig() { yes 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx' 2>/dev/null | head -c 4000000 > "$1"; }
mkbig "$HANDSOFF_QUEUE_DIR/bulk/big_a"; touch -t 200001010000 "$HANDSOFF_QUEUE_DIR/bulk/big_a"
mkbig "$HANDSOFF_QUEUE_DIR/bulk/big_b"; touch -t 200001020000 "$HANDSOFF_QUEUE_DIR/bulk/big_b"
mkbig "$HANDSOFF_QUEUE_DIR/bulk/big_c"; touch -t 200001030000 "$HANDSOFF_QUEUE_DIR/bulk/big_c"
bash "$FS" enqueue prompt '{"small":1}'
# After enqueue, oldest (big_a) must be gone to bring bytes under cap.
assert_file_missing "$HANDSOFF_QUEUE_DIR/bulk/big_a" "oldest big file dropped on byte cap"
cleanup

summary
