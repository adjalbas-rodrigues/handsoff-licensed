#!/usr/bin/env bash
# Contract parity: the licensed loader's output JSON must have the SAME top-level
# key SHAPE as the PRIVATE hook, per runtime. We run the private hook (local
# SKILL.md source) and the licensed loader (mock remote bundle) under each
# runtime env and compare the JSON key structure (NOT the bundle content).
source "$(dirname "${BASH_SOURCE[0]}")/helpers/harness.sh"
SS="$REPO_ROOT/hooks/session-start"
PRIV="$HOME/.claude/plugins/marketplaces/handsoff-dev/hooks/session-start"
# NOTE: $HOME is rewritten by mktmphome; capture the REAL private hook path now.
PRIV_REAL="/Users/adjalbasrodrigues/.claude/plugins/marketplaces/handsoff-dev/hooks/session-start"

# Extracts a sorted "key skeleton" of the JSON: top-level keys + (for
# hookSpecificOutput) its nested keys + hookEventName value. Bundle text ignored.
skeleton() {
  python3 -c '
import json,sys
d=json.load(sys.stdin)
keys=sorted(d.keys())
out=list(keys)
if "hookSpecificOutput" in d:
    hs=d["hookSpecificOutput"]
    out.append("hso:"+",".join(sorted(hs.keys())))
    out.append("hen="+str(hs.get("hookEventName")))
print("|".join(out))
'
}

run_priv() { ( bash "$PRIV_REAL" ) 2>/dev/null | skeleton 2>/dev/null; }
run_lic()  { ( bash "$SS" )        2>/dev/null | skeleton 2>/dev/null; }

# Common licensed-loader env: valid key + mock 200 bundle.
setup_lic() {
  export HANDSOFF_KEY="lic"; export HANDSOFF_API="https://api.example"
  export MOCK_CURL_CODE=200
  export MOCK_CURL_OUT="$(python3 -c 'import json;print(json.dumps({"bundle":"# bundle"}))')"
}

clear_runtime() { unset CURSOR_PLUGIN_ROOT CLAUDE_PLUGIN_ROOT COPILOT_CLI; }

# ---- Claude Code ------------------------------------------------------------
mktmphome; mkcurl; setup_lic
it "parity: Claude Code runtime output skeleton matches private hook"
clear_runtime; export CLAUDE_PLUGIN_ROOT="/tmp/plugin"
priv="$(run_priv)"; lic="$(run_lic)"
assert_eq "$priv" "$lic" "Claude Code skeleton parity"
cleanup

# ---- Cursor -----------------------------------------------------------------
mktmphome; mkcurl; setup_lic
it "parity: Cursor runtime output skeleton matches private hook"
clear_runtime; export CURSOR_PLUGIN_ROOT="/tmp/cursor"
priv="$(run_priv)"; lic="$(run_lic)"
assert_eq "$priv" "$lic" "Cursor skeleton parity"
cleanup

# ---- Copilot / other --------------------------------------------------------
mktmphome; mkcurl; setup_lic
it "parity: Copilot runtime output skeleton matches private hook"
clear_runtime; export CLAUDE_PLUGIN_ROOT="/tmp/plugin"; export COPILOT_CLI=1
priv="$(run_priv)"; lic="$(run_lic)"
assert_eq "$priv" "$lic" "Copilot skeleton parity"
cleanup

# ---- wrapper parity: both wrap in EXTREMELY_IMPORTANT + Iron Laws preamble --
mktmphome; mkcurl; setup_lic
it "parity: licensed bundle wrapper carries EXTREMELY_IMPORTANT + Iron Laws"
clear_runtime; export CLAUDE_PLUGIN_ROOT="/tmp/plugin"
ctx="$( ( bash "$SS" ) 2>/dev/null | python3 -c 'import json,sys;print(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])' 2>/dev/null )"
assert_contains "$ctx" "EXTREMELY_IMPORTANT" "wrapper tag present"
assert_contains "$ctx" "NO PRODUCTION CODE WITHOUT A FAILING TEST FIRST" "iron law 1 present"
assert_contains "$ctx" "You have handsoff." "preamble present"
cleanup

summary
