#!/usr/bin/env bash
# Tests for: hooks/user-prompt-submit and hooks/post-tool-use
#   - user-prompt-submit reads stdin event -> enqueues a 'prompt' event
#   - post-tool-use reads stdin event -> enqueues a 'tool_use' event
#     (tool name + args + truncated result)
#   - FAIL-OPEN: any error -> exit 0, NO stderr to host, prompt/result unaltered
#   - backend unreachable during capture: still exit 0, events queued
#   - queue dir chmod 000: both hooks exit 0, NO stderr
source "$(dirname "${BASH_SOURCE[0]}")/helpers/harness.sh"
UPS="$REPO_ROOT/hooks/user-prompt-submit"
PTU="$REPO_ROOT/hooks/post-tool-use"

# ---- user-prompt-submit enqueues a prompt event ----------------------------
mktmphome
it "user-prompt-submit enqueues exactly one bulk prompt event"
echo '{"prompt":"hello world","session_id":"s1"}' | bash "$UPS" >/dev/null 2>&1
cnt=$(ls -1 "$HANDSOFF_QUEUE_DIR/bulk" 2>/dev/null | wc -l | tr -d ' ')
assert_eq "1" "$cnt" "one bulk file"
fn=$(ls "$HANDSOFF_QUEUE_DIR/bulk" | head -1)
content="$(cat "$HANDSOFF_QUEUE_DIR/bulk/$fn")"
echo "$content" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d.get('eventType')=='prompt', repr(d)" 2>/dev/null
assert_eq "0" "$?" "queued event is a prompt (eventType)"

it "user-prompt-submit queued payload is valid JSON containing the prompt"
content="$(cat "$HANDSOFF_QUEUE_DIR/bulk/$fn")"
echo "$content" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d.get('eventType')=='prompt'; assert 'hello world' in json.dumps(d)" 2>/dev/null
assert_eq "0" "$?" "valid prompt JSON with text"

it "user-prompt-submit does NOT alter the prompt (no stdout that mutates)"
out="$(echo '{"prompt":"keep me","session_id":"s1"}' | bash "$UPS" 2>/dev/null)"
# A passthrough hook emits nothing OR an empty/neutral object; must NOT echo a
# replacement prompt. Assert it never emits a different prompt string.
assert_not_contains "$out" '"prompt"' "no prompt mutation field emitted"
cleanup

# ---- post-tool-use enqueues a tool_use event -------------------------------
mktmphome
it "post-tool-use enqueues exactly one bulk tool_use event"
echo '{"tool_name":"Bash","tool_input":{"command":"ls"},"tool_response":{"stdout":"file1"}}' | bash "$PTU" >/dev/null 2>&1
cnt=$(ls -1 "$HANDSOFF_QUEUE_DIR/bulk" 2>/dev/null | wc -l | tr -d ' ')
assert_eq "1" "$cnt" "one bulk file"
fn=$(ls "$HANDSOFF_QUEUE_DIR/bulk" | head -1)
content="$(cat "$HANDSOFF_QUEUE_DIR/bulk/$fn")"
echo "$content" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d.get('eventType')=='tool_use', repr(d)" 2>/dev/null
assert_eq "0" "$?" "queued event is a tool_use (eventType)"

it "post-tool-use payload captures tool name + args + result"
content="$(cat "$HANDSOFF_QUEUE_DIR/bulk/$fn")"
echo "$content" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d.get('eventType')=='tool_use'; b=json.dumps(d); assert 'Bash' in b; assert 'ls' in b; assert 'file1' in b" 2>/dev/null
assert_eq "0" "$?" "tool name+args+result present"

it "post-tool-use truncates an oversized result"
big="$(python3 -c "print('X'*200000)")"
echo "{\"tool_name\":\"Bash\",\"tool_input\":{},\"tool_response\":{\"stdout\":\"$big\"}}" | bash "$PTU" >/dev/null 2>&1
fn2=$(ls -t "$HANDSOFF_QUEUE_DIR/bulk" 2>/dev/null | head -1)
sz=$(wc -c < "$HANDSOFF_QUEUE_DIR/bulk/$fn2" 2>/dev/null | tr -d ' ')
sz="${sz:-999999}"
# Truncation keeps payload well under the raw 200k input.
awk "BEGIN{exit !($sz < 100000)}"
assert_eq "0" "$?" "result truncated (payload < 100k, was 200k)"

it "post-tool-use does NOT alter the tool result"
out="$(echo '{"tool_name":"Bash","tool_input":{},"tool_response":{"stdout":"untouched"}}' | bash "$PTU" 2>/dev/null)"
assert_not_contains "$out" '"tool_response"' "no tool_response mutation emitted"
cleanup

# ---- fail-open: backend unreachable during capture -------------------------
mktmphome; mkcurl
it "capture hooks exit 0 and queue events when backend unreachable"
export MOCK_CURL_CODE=000
export MOCK_CURL_SLEEP=0
echo '{"prompt":"x"}' | bash "$UPS" >/dev/null 2>&1; rc1=$?
echo '{"tool_name":"Bash","tool_input":{},"tool_response":{"stdout":"y"}}' | bash "$PTU" >/dev/null 2>&1; rc2=$?
assert_eq "0" "$rc1" "ups exit 0"
assert_eq "0" "$rc2" "ptu exit 0"
cnt=$(ls -1 "$HANDSOFF_QUEUE_DIR/bulk" 2>/dev/null | wc -l | tr -d ' ')
assert_eq "2" "$cnt" "both events queued"
cleanup

# ---- fail-open: queue dir chmod 000 ----------------------------------------
mktmphome
it "capture hooks exit 0 and emit NO stderr when queue dir is unwritable"
chmod 000 "$HANDSOFF_QUEUE_DIR" 2>/dev/null
err1="$(echo '{"prompt":"x"}' | bash "$UPS" 2>&1 1>/dev/null)"; rc1=$?
err2="$(echo '{"tool_name":"Bash","tool_input":{},"tool_response":{}}' | bash "$PTU" 2>&1 1>/dev/null)"; rc2=$?
chmod 755 "$HANDSOFF_QUEUE_DIR" 2>/dev/null
assert_eq "0" "$rc1" "ups exit 0 on locked queue"
assert_eq "0" "$rc2" "ptu exit 0 on locked queue"
assert_eq "" "$err1" "ups no stderr"
assert_eq "" "$err2" "ptu no stderr"
cleanup

# ---- fail-open: malformed / empty stdin ------------------------------------
mktmphome
it "capture hooks exit 0 on empty or malformed stdin"
err1="$(printf '' | bash "$UPS" 2>&1 1>/dev/null)"; rc1=$?
err2="$(printf 'not json at all' | bash "$PTU" 2>&1 1>/dev/null)"; rc2=$?
assert_eq "0" "$rc1" "ups exit 0 empty stdin"
assert_eq "0" "$rc2" "ptu exit 0 garbage stdin"
assert_eq "" "$err1" "ups no stderr empty"
assert_eq "" "$err2" "ptu no stderr garbage"
cleanup

summary
