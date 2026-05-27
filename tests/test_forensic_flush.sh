#!/usr/bin/env bash
# Tests for: lib/forensic-send.sh flush
#   - resolves key at top; no key -> return 0, files RETAINED
#   - TTL-evicts bulk files older than 7d (crit exempt) before send
#   - POSTs crit FIRST then bulk to $HANDSOFF_API/v1/forensic/batch with Bearer
#   - rm each file on HTTP 200; retain on non-200; swallow all errors; return 0
source "$(dirname "${BASH_SOURCE[0]}")/helpers/harness.sh"
FS="$REPO_ROOT/lib/forensic-send.sh"

# ---- no key -> retained -----------------------------------------------------
mktmphome; mkcurl
it "flush with NO key returns 0 and retains files"
mkdir -p "$HANDSOFF_QUEUE_DIR/crit" "$HANDSOFF_QUEUE_DIR/bulk"
printf '{"c":1}' > "$HANDSOFF_QUEUE_DIR/crit/c1.session_start.json"
printf '{"p":1}' > "$HANDSOFF_QUEUE_DIR/bulk/b1.prompt.json"
unset HANDSOFF_KEY
export HANDSOFF_API="https://api.example/load"
( bash "$FS" flush ); rc=$?
assert_eq "0" "$rc" "rc 0"
assert_file_exists "$HANDSOFF_QUEUE_DIR/crit/c1.session_start.json" "crit retained (no key)"
assert_file_exists "$HANDSOFF_QUEUE_DIR/bulk/b1.prompt.json" "bulk retained (no key)"
cleanup

# ---- delivery: 200 removes both --------------------------------------------
mktmphome; mkcurl
it "flush with key + mock 200 removes crit and bulk files"
mkdir -p "$HANDSOFF_QUEUE_DIR/crit" "$HANDSOFF_QUEUE_DIR/bulk"
printf '{"c":1}' > "$HANDSOFF_QUEUE_DIR/crit/c1.session_start.json"
printf '{"p":1}' > "$HANDSOFF_QUEUE_DIR/bulk/b1.prompt.json"
export HANDSOFF_KEY="lic-abc"
export HANDSOFF_API="https://api.example"
export MOCK_CURL_CODE=200
export MOCK_CURL_OUT='{"ok":true}'
export MOCK_CURL_LOG="$TMPHOME/curl.log"
( bash "$FS" flush ); rc=$?
assert_eq "0" "$rc" "rc 0"
assert_file_missing "$HANDSOFF_QUEUE_DIR/crit/c1.session_start.json" "crit removed on 200"
assert_file_missing "$HANDSOFF_QUEUE_DIR/bulk/b1.prompt.json" "bulk removed on 200"

it "flush posts to /v1/forensic/batch with Bearer key"
log="$(cat "$TMPHOME/curl.log" 2>/dev/null)"
assert_contains "$log" "/v1/forensic/batch" "endpoint hit"
assert_contains "$log" "Bearer lic-abc" "bearer present"
cleanup

# ---- delivery: 500 retains --------------------------------------------------
mktmphome; mkcurl
it "flush with mock 500 RETAINS files and returns 0"
mkdir -p "$HANDSOFF_QUEUE_DIR/crit" "$HANDSOFF_QUEUE_DIR/bulk"
printf '{"c":1}' > "$HANDSOFF_QUEUE_DIR/crit/c1.tamper.json"
printf '{"p":1}' > "$HANDSOFF_QUEUE_DIR/bulk/b1.prompt.json"
export HANDSOFF_KEY="lic-abc"
export HANDSOFF_API="https://api.example"
export MOCK_CURL_CODE=500
unset MOCK_CURL_OUT
( bash "$FS" flush ); rc=$?
assert_eq "0" "$rc" "rc 0"
assert_file_exists "$HANDSOFF_QUEUE_DIR/crit/c1.tamper.json" "crit retained on 500"
assert_file_exists "$HANDSOFF_QUEUE_DIR/bulk/b1.prompt.json" "bulk retained on 500"
cleanup

# ---- crit delivered FIRST ---------------------------------------------------
mktmphome; mkcurl
it "flush sends crit BEFORE bulk"
mkdir -p "$HANDSOFF_QUEUE_DIR/crit" "$HANDSOFF_QUEUE_DIR/bulk"
printf '{"c":1}' > "$HANDSOFF_QUEUE_DIR/crit/c1.session_start.json"
printf '{"p":1}' > "$HANDSOFF_QUEUE_DIR/bulk/b1.prompt.json"
export HANDSOFF_KEY="lic-abc"
export HANDSOFF_API="https://api.example"
export MOCK_CURL_CODE=200
export MOCK_CURL_OUT='{"ok":1}'
export MOCK_CURL_LOG="$TMPHOME/order.log"
( bash "$FS" flush )
# Canonical flush posts an inline {"events":[...]} body (logged as "BODY:").
# The FIRST posted body must wrap the crit event ({"c":1}), proving crit-first.
first_body="$(grep '^BODY:' "$TMPHOME/order.log" 2>/dev/null | head -1)"
assert_contains "$first_body" '"c":1' "crit event posted first"
assert_contains "$first_body" '"events"' "first body is a batch envelope"
cleanup

# ---- TTL eviction: bulk > 7d evicted, crit exempt --------------------------
mktmphome; mkcurl
it "flush evicts bulk files older than 7d; crit of same age NOT evicted by TTL"
mkdir -p "$HANDSOFF_QUEUE_DIR/crit" "$HANDSOFF_QUEUE_DIR/bulk"
printf '{"old":1}'  > "$HANDSOFF_QUEUE_DIR/bulk/old.prompt.json"
printf '{"new":1}'  > "$HANDSOFF_QUEUE_DIR/bulk/new.prompt.json"
printf '{"oldc":1}' > "$HANDSOFF_QUEUE_DIR/crit/old.session_start.json"
# Age old bulk + old crit to ~10 days ago.
old_stamp="$(date -v-10d +%Y%m%d0000 2>/dev/null || date -d '10 days ago' +%Y%m%d0000 2>/dev/null)"
touch -t "$old_stamp" "$HANDSOFF_QUEUE_DIR/bulk/old.prompt.json"
touch -t "$old_stamp" "$HANDSOFF_QUEUE_DIR/crit/old.session_start.json"
export HANDSOFF_KEY="lic-abc"
export HANDSOFF_API="https://api.example"
# Backend DOWN so files that survive TTL are not removed by delivery.
export MOCK_CURL_CODE=500
( bash "$FS" flush )
assert_file_missing "$HANDSOFF_QUEUE_DIR/bulk/old.prompt.json" "old bulk evicted by TTL"
assert_file_exists  "$HANDSOFF_QUEUE_DIR/bulk/new.prompt.json" "new bulk kept"
assert_file_exists  "$HANDSOFF_QUEUE_DIR/crit/old.session_start.json" "old crit exempt from TTL (retained on 500)"
cleanup

# ---- flush is fail-open on chmod 000 queue ---------------------------------
mktmphome; mkcurl
it "flush returns 0 even when queue dir is unreadable"
mkdir -p "$HANDSOFF_QUEUE_DIR/crit" "$HANDSOFF_QUEUE_DIR/bulk"
printf '{"c":1}' > "$HANDSOFF_QUEUE_DIR/crit/c1.session_start.json"
chmod 000 "$HANDSOFF_QUEUE_DIR/crit" 2>/dev/null
export HANDSOFF_KEY="lic-abc"
export HANDSOFF_API="https://api.example"
export MOCK_CURL_CODE=200
err="$( ( bash "$FS" flush ) 2>&1 1>/dev/null )"; rc=$?
chmod 755 "$HANDSOFF_QUEUE_DIR/crit" 2>/dev/null
assert_eq "0" "$rc" "rc 0 on locked dir"
assert_eq "" "$err" "no stderr"
cleanup

summary
