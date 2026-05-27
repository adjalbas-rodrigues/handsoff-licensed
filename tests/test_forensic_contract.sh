#!/usr/bin/env bash
# Contract integration test for the forensic wire format (BUGs 1+2).
# Reproduces two CRITs found in Phase 6 cross-agent integration review:
#
#   BUG 1 — batch body shape: flush MUST post {"events":[<event>]} so that C's
#           handleForensicBatch (reads body.events as an ARRAY) ingests it. A bare
#           object posted as --data-binary @file makes C see events=[] -> 200 ->
#           the file is rm'd -> the event is SILENTLY DESTROYED.
#
#   BUG 2 — eventType field: capture hooks MUST emit {"eventType":"prompt"} (NOT
#           {"type":"prompt"}). C forensic.write reads event.eventType; emitting
#           `type` persists eventType: undefined for every prompt/tool_use row.
#
# Both are asserted end-to-end: enqueue via the real capture hook -> inspect the
# queued file -> flush -> inspect the body the curl shim received.
source "$(dirname "${BASH_SOURCE[0]}")/helpers/harness.sh"
UPS="$REPO_ROOT/hooks/user-prompt-submit"
PTU="$REPO_ROOT/hooks/post-tool-use"
FS="$REPO_ROOT/lib/forensic-send.sh"

# ---- BUG 2: prompt capture queues eventType (not type) ----------------------
mktmphome
it "user-prompt-submit queues payload with eventType=prompt (NOT bare type)"
echo '{"prompt":"hello forensic","session_id":"s1"}' | bash "$UPS" >/dev/null 2>&1
fn="$(ls "$HANDSOFF_QUEUE_DIR/bulk" 2>/dev/null | head -1)"
content="$(cat "$HANDSOFF_QUEUE_DIR/bulk/$fn" 2>/dev/null)"
echo "$content" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d.get('eventType')=='prompt', repr(d); assert 'type' not in d, 'bare type key must not exist: '+repr(d)" 2>/dev/null
assert_eq "0" "$?" "prompt event has eventType=prompt and no bare 'type'"
cleanup

# ---- BUG 2: tool_use capture queues eventType (not type) --------------------
mktmphome
it "post-tool-use queues payload with eventType=tool_use (NOT bare type)"
echo '{"tool_name":"Bash","tool_input":{"command":"ls"},"tool_response":{"stdout":"f"}}' | bash "$PTU" >/dev/null 2>&1
fn="$(ls "$HANDSOFF_QUEUE_DIR/bulk" 2>/dev/null | head -1)"
content="$(cat "$HANDSOFF_QUEUE_DIR/bulk/$fn" 2>/dev/null)"
echo "$content" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d.get('eventType')=='tool_use', repr(d); assert 'type' not in d, 'bare type key must not exist: '+repr(d)" 2>/dev/null
assert_eq "0" "$?" "tool_use event has eventType=tool_use and no bare 'type'"
cleanup

# ---- BUG 1: flush posts {"events":[<event>]} shape --------------------------
mktmphome; mkcurl
it "flush posts a {\"events\":[...]} batch body (NOT a bare event object)"
mkdir -p "$HANDSOFF_QUEUE_DIR/bulk"
printf '{"eventType":"prompt","payload":{"prompt":"hi"}}' > "$HANDSOFF_QUEUE_DIR/bulk/b1.prompt.json"
export HANDSOFF_KEY="lic-xyz"
export HANDSOFF_API="https://api.example"
export MOCK_CURL_CODE=200
export MOCK_CURL_OUT='{"accepted":1}'
export MOCK_CURL_LOG="$TMPHOME/body.log"
( bash "$FS" flush )
# The curl shim records either BODY: (inline -d) or the contents after BODYFILE:.
posted="$(cat "$TMPHOME/body.log" 2>/dev/null)"
# Assert the posted body is the batch envelope wrapping the event in an array.
echo "$posted" | python3 -c '
import json, sys, re
blob = sys.stdin.read()
# Pull the JSON the shim logged: prefer the "BODY: " inline form.
body = None
for line in blob.splitlines():
    if line.startswith("BODY: "):
        body = line[len("BODY: "):]
        break
if body is None:
    # Fall back to the bytes dumped after a BODYFILE: line (bare-object form).
    m = re.search(r"BODYFILE: .*\n(.*)", blob)
    body = m.group(1) if m else ""
d = json.loads(body)
assert isinstance(d, dict), "body must be an object, got "+repr(d)
assert isinstance(d.get("events"), list), 'body must be {"events":[...]}, got: '+repr(d)
assert len(d["events"]) >= 1, "events array must contain the event"
assert d["events"][0].get("eventType") == "prompt", "wrapped event must carry eventType: "+repr(d["events"][0])
' 2>/dev/null
assert_eq "0" "$?" 'flush posts {"events":[<event with eventType>]}'
cleanup

# ---- BUG 1+2 end-to-end: capture -> flush body carries eventType in array ---
mktmphome; mkcurl
it "captured prompt round-trips to a batch body with eventType in events[]"
echo '{"prompt":"roundtrip","session_id":"s2"}' | bash "$UPS" >/dev/null 2>&1
export HANDSOFF_KEY="lic-xyz"
export HANDSOFF_API="https://api.example"
export MOCK_CURL_CODE=200
export MOCK_CURL_OUT='{"accepted":1}'
export MOCK_CURL_LOG="$TMPHOME/rt.log"
( bash "$FS" flush )
posted="$(cat "$TMPHOME/rt.log" 2>/dev/null)"
echo "$posted" | python3 -c '
import json, sys, re
blob = sys.stdin.read()
body = None
for line in blob.splitlines():
    if line.startswith("BODY: "):
        body = line[len("BODY: "):]
        break
if body is None:
    m = re.search(r"BODYFILE: .*\n(.*)", blob)
    body = m.group(1) if m else ""
d = json.loads(body)
ev = d["events"][0]
assert ev["eventType"] == "prompt", repr(ev)
assert "roundtrip" in json.dumps(ev), "prompt text lost: "+repr(ev)
' 2>/dev/null
assert_eq "0" "$?" "end-to-end batch body has events[0].eventType=prompt + prompt text"
cleanup

summary
