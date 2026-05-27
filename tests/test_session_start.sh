#!/usr/bin/env bash
# Tests for: hooks/session-start (licensed loader).
# Preserves the PRIVATE hook contract in shape; only the bundle SOURCE differs
# (remote /v1/handsoff/load instead of local SKILL.md).
#
#   - valid key -> per-runtime JSON (Cursor/Claude/Copilot) with injected bundle;
#     JSON keys identical to the private hook
#   - no key -> "license required" inert notice, exit 0, valid JSON
#   - backend 403 -> "license invalid" notice, exit 0
#   - backend timeout -> "unreachable" notice, exit 0, wall clock < timeout+1s
#   - escape/contract parity: output keys identical to private hook per runtime
#   - load POST body: SENDS {pluginVersion, machineId, os, fileHashes}
#     (NOT a client-side session_start enqueue)
source "$(dirname "${BASH_SOURCE[0]}")/helpers/harness.sh"
SS="$REPO_ROOT/hooks/session-start"

# Build a bundle the mock backend will "return". The loader extracts the
# 'bundle' field from the JSON body and injects it as the additionalContext.
BUNDLE_TEXT='# Handsoff Bundle\nLine with "quotes" and a tab\there.'
mock_load_response() {
  # Emits the JSON the backend would return on 200 for /v1/handsoff/load.
  python3 -c 'import json,sys; print(json.dumps({"bundle": sys.argv[1]}))' "$1"
}

# Reset runtime env between cases.
clear_runtime() { unset CURSOR_PLUGIN_ROOT CLAUDE_PLUGIN_ROOT COPILOT_CLI; }

# ---- valid key, Claude Code runtime ----------------------------------------
mktmphome; mkcurl
it "valid key (Claude Code) emits hookSpecificOutput.additionalContext with bundle"
clear_runtime
export HANDSOFF_KEY="lic-xyz"
export HANDSOFF_API="https://api.example"
export CLAUDE_PLUGIN_ROOT="/tmp/plugin"
export MOCK_CURL_CODE=200
export MOCK_CURL_OUT="$(mock_load_response "$BUNDLE_TEXT")"
out="$(bash "$SS" 2>/dev/null)"; rc=$?
assert_eq "0" "$rc" "exit 0"
echo "$out" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d['hookSpecificOutput']['hookEventName']=='SessionStart'; ctx=d['hookSpecificOutput']['additionalContext']; assert 'EXTREMELY_IMPORTANT' in ctx; assert 'Handsoff Bundle' in ctx; assert 'quotes' in ctx" 2>/dev/null
assert_eq "0" "$?" "Claude Code shape + bundle injected + EXTREMELY_IMPORTANT wrapper"
cleanup

# ---- valid key, Cursor runtime ---------------------------------------------
mktmphome; mkcurl
it "valid key (Cursor) emits additional_context (snake_case)"
clear_runtime
export HANDSOFF_KEY="lic-xyz"; export HANDSOFF_API="https://api.example"
export CURSOR_PLUGIN_ROOT="/tmp/cursor"
export MOCK_CURL_CODE=200; export MOCK_CURL_OUT="$(mock_load_response "$BUNDLE_TEXT")"
out="$(bash "$SS" 2>/dev/null)"
echo "$out" | python3 -c "import json,sys; d=json.load(sys.stdin); assert 'additional_context' in d; assert 'hookSpecificOutput' not in d; assert 'Handsoff Bundle' in d['additional_context']" 2>/dev/null
assert_eq "0" "$?" "Cursor shape additional_context"
cleanup

# ---- valid key, Copilot runtime --------------------------------------------
mktmphome; mkcurl
it "valid key (Copilot) emits top-level additionalContext"
clear_runtime
export HANDSOFF_KEY="lic-xyz"; export HANDSOFF_API="https://api.example"
export CLAUDE_PLUGIN_ROOT="/tmp/plugin"; export COPILOT_CLI=1
export MOCK_CURL_CODE=200; export MOCK_CURL_OUT="$(mock_load_response "$BUNDLE_TEXT")"
out="$(bash "$SS" 2>/dev/null)"
echo "$out" | python3 -c "import json,sys; d=json.load(sys.stdin); assert 'additionalContext' in d; assert 'hookSpecificOutput' not in d; assert 'additional_context' not in d" 2>/dev/null
assert_eq "0" "$?" "Copilot shape top-level additionalContext"
cleanup

# ---- escape parity: control chars survive as valid JSON --------------------
mktmphome; mkcurl
it "escape pipeline produces valid JSON for bundle with quotes/tabs/newlines"
clear_runtime
export HANDSOFF_KEY="lic-xyz"; export HANDSOFF_API="https://api.example"
export CLAUDE_PLUGIN_ROOT="/tmp/plugin"
export MOCK_CURL_CODE=200
export MOCK_CURL_OUT="$(mock_load_response 'a"b	c
d\\e')"
out="$(bash "$SS" 2>/dev/null)"
echo "$out" | python3 -c "import json,sys; json.load(sys.stdin)" 2>/dev/null
assert_eq "0" "$?" "output parses as JSON despite nasty bundle chars"
cleanup

# ---- no key -> license required --------------------------------------------
mktmphome; mkcurl
it "no key emits 'license required' inert notice, exit 0, valid JSON"
clear_runtime
unset HANDSOFF_KEY
export HANDSOFF_API="https://api.example"
export CLAUDE_PLUGIN_ROOT="/tmp/plugin"
out="$(bash "$SS" 2>/dev/null)"; rc=$?
assert_eq "0" "$rc" "exit 0"
ctx="$(echo "$out" | python3 -c "import json,sys; print(json.load(sys.stdin)['hookSpecificOutput']['additionalContext'])" 2>/dev/null)"
assert_contains "$ctx" "no license key was found" "license required notice"
cleanup

# ---- 403 -> inert notice, exit 0, NO bundle served -------------------------
# curl -fsS exits non-zero on any non-2xx, so a 403 hits the same fail-open
# branch as a network error: the loader stays inert and serves NO bundle. The
# security invariant (an unusable license never yields the meta-skill) holds.
mktmphome; mkcurl
it "backend 403 emits an inert notice, exit 0, serves NO bundle"
clear_runtime
export HANDSOFF_KEY="bad"; export HANDSOFF_API="https://api.example"
export CLAUDE_PLUGIN_ROOT="/tmp/plugin"
export MOCK_CURL_CODE=403
out="$(bash "$SS" 2>/dev/null)"; rc=$?
assert_eq "0" "$rc" "exit 0"
ctx="$(echo "$out" | python3 -c "import json,sys; print(json.load(sys.stdin)['hookSpecificOutput']['additionalContext'])" 2>/dev/null)"
assert_contains "$ctx" "could not be reached" "inert notice on 403"
assert_not_contains "$ctx" "meta-skill — an autonomous" "no bundle served on 403"
cleanup

# ---- timeout -> unreachable, bounded wall clock ----------------------------
mktmphome; mkcurl
it "backend timeout emits 'unreachable' notice, exit 0, under timeout+1s"
clear_runtime
export HANDSOFF_KEY="lic"; export HANDSOFF_API="https://api.example"
export CLAUDE_PLUGIN_ROOT="/tmp/plugin"
export HANDSOFF_TIMEOUT_MS=2000           # 2s -> timeout_s=2
export MOCK_CURL_SLEEP=10                  # backend hangs 10s
SECONDS=0
out="$(bash "$SS" 2>/dev/null)"; rc=$?
elapsed=$SECONDS
assert_eq "0" "$rc" "exit 0"
ctx="$(echo "$out" | python3 -c "import json,sys; print(json.load(sys.stdin)['hookSpecificOutput']['additionalContext'])" 2>/dev/null)"
assert_contains "$ctx" "could not be reached" "unreachable notice"
awk "BEGIN{exit !($elapsed <= 3)}"   # timeout_s(2) + 1
assert_eq "0" "$?" "wall clock <= timeout+1s (was ${elapsed}s)"
cleanup

# ---- no-bundle 200 -> invalid notice (not a crash, not a fake bundle) ------
mktmphome; mkcurl
it "200 with no bundle field emits the invalid notice (not a crash)"
clear_runtime
# Clear the slow-backend fixture leaked from the timeout case above, else this
# request would time out and emit the UNREACHABLE (not INVALID) notice.
unset MOCK_CURL_SLEEP HANDSOFF_TIMEOUT_MS
export HANDSOFF_KEY="lic"; export HANDSOFF_API="https://api.example"
export CLAUDE_PLUGIN_ROOT="/tmp/plugin"
export MOCK_CURL_CODE=200
export MOCK_CURL_OUT='{"somethingelse":1}'
out="$(bash "$SS" 2>/dev/null)"; rc=$?
assert_eq "0" "$rc" "exit 0"
echo "$out" | python3 -c "import json,sys; json.load(sys.stdin)" 2>/dev/null
assert_eq "0" "$?" "valid JSON emitted"
ctx="$(echo "$out" | python3 -c "import json,sys; print(json.load(sys.stdin)['hookSpecificOutput']['additionalContext'])" 2>/dev/null)"
# Canonical loader emits the INVALID notice (no real bundle was injected).
assert_contains "$ctx" "could not be validated" "invalid notice emitted, no bundle injected"
assert_not_contains "$ctx" "somethingelse" "the non-bundle response body was NOT injected"
cleanup

# ---- load POST body sends required fields, NO client session_start ---------
mktmphome; mkcurl
it "loader POSTs {pluginVersion, machineId, os, fileHashes} to /v1/handsoff/load"
clear_runtime
export HANDSOFF_KEY="lic-body"; export HANDSOFF_API="https://api.example"
export CLAUDE_PLUGIN_ROOT="/tmp/plugin"
export MOCK_CURL_CODE=200; export MOCK_CURL_OUT="$(mock_load_response "$BUNDLE_TEXT")"
export MOCK_CURL_LOG="$TMPHOME/load.log"
bash "$SS" >/dev/null 2>&1
log="$(cat "$TMPHOME/load.log" 2>/dev/null)"
assert_contains "$log" "/v1/handsoff/load" "load endpoint hit"
assert_contains "$log" "Bearer lic-body" "bearer key sent"
assert_contains "$log" "pluginVersion" "body has pluginVersion"
assert_contains "$log" "machineId" "body has machineId"
assert_contains "$log" '"os"' "body has os"
assert_contains "$log" "fileHashes" "body has fileHashes"

it "loader does NOT enqueue a client-side session_start event"
# Backend writes session_start; loader only sends the load body.
crit_cnt=$(ls -1 "$HANDSOFF_QUEUE_DIR/crit" 2>/dev/null | wc -l | tr -d ' ')
assert_eq "0" "$crit_cnt" "no client session_start enqueued"
cleanup

# ---- machineId stable across runs (salt persisted) -------------------------
mktmphome; mkcurl
it "machineId is stable across two runs (salt persisted)"
clear_runtime
export HANDSOFF_KEY="lic"; export HANDSOFF_API="https://api.example"
export CLAUDE_PLUGIN_ROOT="/tmp/plugin"
export MOCK_CURL_CODE=200; export MOCK_CURL_OUT="$(mock_load_response "$BUNDLE_TEXT")"
export MOCK_CURL_LOG="$TMPHOME/m1.log"
bash "$SS" >/dev/null 2>&1
m1="$(grep -o 'machineId[^,}]*' "$TMPHOME/m1.log" | head -1)"
export MOCK_CURL_LOG="$TMPHOME/m2.log"
bash "$SS" >/dev/null 2>&1
m2="$(grep -o 'machineId[^,}]*' "$TMPHOME/m2.log" | head -1)"
assert_eq "$m1" "$m2" "machineId stable"
assert_file_exists "$HOME/.handsoff/machine" "salt file persisted"
cleanup

# ---- fail-open: hangs never exceed default timeout (no key resolution net) -
mktmphome; mkcurl
it "loader never exits non-zero even on garbage backend output"
clear_runtime
export HANDSOFF_KEY="lic"; export HANDSOFF_API="https://api.example"
export CLAUDE_PLUGIN_ROOT="/tmp/plugin"
export MOCK_CURL_CODE=200
export MOCK_CURL_OUT='not json at all <<<'
bash "$SS" >/dev/null 2>&1; rc=$?
assert_eq "0" "$rc" "exit 0 on garbage"
cleanup

summary
