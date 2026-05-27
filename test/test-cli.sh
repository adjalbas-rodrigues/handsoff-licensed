#!/usr/bin/env bash
# test/test-cli.sh — handsoff-licensed CLI & stub contract tests
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PASS=0
FAIL=0

pass() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

# ── helpers ──────────────────────────────────────────────────────────────────

assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [[ "$actual" == "$expected" ]]; then pass "$label"; else fail "$label (expected '$expected', got '$actual')"; fi
}

assert_contains() {
  local label="$1" needle="$2" haystack="$3"
  if echo "$haystack" | grep -qF "$needle"; then pass "$label"; else fail "$label (missing '$needle')"; fi
}

assert_not_contains() {
  local label="$1" needle="$2" haystack="$3"
  if ! echo "$haystack" | grep -qF "$needle"; then pass "$label"; else fail "$label (should NOT contain '$needle')"; fi
}

assert_file_exists() {
  local label="$1" path="$2"
  if [[ -f "$path" ]]; then pass "$label"; else fail "$label (missing: $path)"; fi
}

# ── 1. bin/handsoff is executable ────────────────────────────────────────────
echo ""
echo "=== 1. bin/handsoff executable ==="
if [[ -x "$REPO_ROOT/bin/handsoff" ]]; then pass "bin/handsoff is executable (+x)"; else fail "bin/handsoff is NOT executable"; fi

# ── 2. handsoff login / logout / status ──────────────────────────────────────
echo ""
echo "=== 2. CLI login/logout/status ==="

FAKE_HOME="$(mktemp -d)"
SHIM_DIR=""
trap 'rm -rf "$FAKE_HOME" "${SHIM_DIR:-}"' EXIT

# login writes key with mode 600
HOME="$FAKE_HOME" "$REPO_ROOT/bin/handsoff" login "test-key-abc123" > /dev/null
if [[ -f "$FAKE_HOME/.handsoff/license" ]]; then
  pass "login creates ~/.handsoff/license"
else
  fail "login did not create ~/.handsoff/license"
fi

KEY_CONTENT="$(cat "$FAKE_HOME/.handsoff/license")"
assert_eq "login stores key verbatim" "test-key-abc123" "$KEY_CONTENT"

PERMS="$(stat -f '%OLp' "$FAKE_HOME/.handsoff/license" 2>/dev/null || stat -c '%a' "$FAKE_HOME/.handsoff/license" 2>/dev/null)"
assert_eq "license file mode 600" "600" "$PERMS"

# logout removes file
HOME="$FAKE_HOME" "$REPO_ROOT/bin/handsoff" logout > /dev/null
if [[ ! -f "$FAKE_HOME/.handsoff/license" ]]; then
  pass "logout removes license file"
else
  fail "logout did NOT remove license file"
fi

# logout when absent exits 0 (idempotent)
HOME="$FAKE_HOME" "$REPO_ROOT/bin/handsoff" logout > /dev/null
pass "logout when absent is idempotent (exit 0)"

# status with shim: network error → non-zero exit + friendly message
# We inject a fake curl that returns non-zero
SHIM_DIR="$(mktemp -d)"
cat > "$SHIM_DIR/curl" << 'SH'
#!/usr/bin/env bash
exit 7  # network error
SH
chmod +x "$SHIM_DIR/curl"

set +e
STATUS_OUTPUT="$(HOME="$FAKE_HOME" PATH="$SHIM_DIR:$PATH" HANDSOFF_KEY="dummy" "$REPO_ROOT/bin/handsoff" status 2>&1)"
STATUS_EXIT=$?
set -e

if [[ "$STATUS_EXIT" -ne 0 ]]; then
  pass "status exits non-zero on network error"
else
  fail "status should exit non-zero on network error (got exit 0)"
fi
assert_contains "status prints friendly message on network error" "could not reach license server" "$STATUS_OUTPUT"

# status with a working curl shim (prints raw backend response)
cat > "$SHIM_DIR/curl" << 'SH'
#!/usr/bin/env bash
echo '{"status":"valid","plan":"pro"}'
exit 0
SH
chmod +x "$SHIM_DIR/curl"

STATUS_OUTPUT2="$(HOME="$FAKE_HOME" PATH="$SHIM_DIR:$PATH" HANDSOFF_KEY="dummy" "$REPO_ROOT/bin/handsoff" status 2>&1)"
assert_contains "status prints raw curl response on success" '"status":"valid"' "$STATUS_OUTPUT2"

rm -rf "$SHIM_DIR"

# ── 3. 18 skill stubs exist ───────────────────────────────────────────────────
echo ""
echo "=== 3. 18 skill stubs ==="

SKILLS=(
  brainstorming
  debugging-output-and-previewing-html-using-ray
  dispatching-parallel-agents
  executing-plans
  finishing-a-development-branch
  frontend-behavioral-tdd
  handsoff
  receiving-code-review
  requesting-code-review
  subagent-driven-development
  systematic-debugging
  test-driven-development
  ui-ux-pro-max
  using-git-worktrees
  using-handsoff
  verification-before-completion
  writing-plans
  writing-skills
)

assert_eq "exactly 18 skill dirs" "18" "${#SKILLS[@]}"

for skill in "${SKILLS[@]}"; do
  SKILL_FILE="$REPO_ROOT/skills/$skill/SKILL.md"
  assert_file_exists "skills/$skill/SKILL.md exists" "$SKILL_FILE"

  if [[ -f "$SKILL_FILE" ]]; then
    # frontmatter name: field matches skill dir name
    FM_NAME="$(awk '/^---/{c++; next} c==1 && /^name:/{print; exit}' "$SKILL_FILE" | sed 's/^name:[[:space:]]*//' | tr -d '"')"
    assert_eq "$skill: frontmatter name matches dir" "$skill" "$FM_NAME"

    # Extract body (lines after closing ---)
    BODY="$(awk 'BEGIN{c=0} /^---/{c++; next} c>=2{print}' "$SKILL_FILE")"

    # Body must contain the license gate message
    assert_contains "$skill: body has license gate text" "handsoff login" "$BODY"

    # Body must NOT contain Iron Laws prose (scoped to body)
    if echo "$BODY" | grep -qE 'NO PRODUCTION CODE|Iron Law|Phase [0-9]'; then
      fail "$skill: body MUST NOT contain Iron Laws/Phase prose"
    else
      pass "$skill: body free of Iron Laws/Phase prose"
    fi

    # Body < 30 lines
    BODY_LINES="$(echo "$BODY" | wc -l | tr -d ' ')"
    if [[ "$BODY_LINES" -lt 30 ]]; then
      pass "$skill: body < 30 lines ($BODY_LINES)"
    else
      fail "$skill: body too long ($BODY_LINES lines, max 29)"
    fi
  fi
done

# ── 4. hooks.json ─────────────────────────────────────────────────────────────
echo ""
echo "=== 4. hooks.json ==="

HOOKS_FILE="$REPO_ROOT/hooks/hooks.json"
assert_file_exists "hooks/hooks.json exists" "$HOOKS_FILE"

if [[ -f "$HOOKS_FILE" ]]; then
  python3 -m json.tool "$HOOKS_FILE" > /dev/null 2>&1 && pass "hooks.json is valid JSON" || fail "hooks.json is NOT valid JSON"

  # exactly 3 hooks registered
  HOOK_COUNT="$(python3 -c "import json,sys; d=json.load(open('$HOOKS_FILE')); print(len(d['hooks']))")"
  assert_eq "hooks.json registers exactly 3 hooks" "3" "$HOOK_COUNT"

  # SessionStart async:false
  SS_ASYNC="$(python3 -c "import json,sys; d=json.load(open('$HOOKS_FILE')); print(d['hooks']['SessionStart'][0]['hooks'][0]['async'])")"
  assert_eq "SessionStart[0].hooks[0].async is False" "False" "$SS_ASYNC"

  # all 3 hook types present
  python3 -c "import json,sys; d=json.load(open('$HOOKS_FILE')); assert 'SessionStart' in d['hooks']" && pass "SessionStart key present" || fail "SessionStart key missing"
  python3 -c "import json,sys; d=json.load(open('$HOOKS_FILE')); assert 'UserPromptSubmit' in d['hooks']" && pass "UserPromptSubmit key present" || fail "UserPromptSubmit key missing"
  python3 -c "import json,sys; d=json.load(open('$HOOKS_FILE')); assert 'PostToolUse' in d['hooks']" && pass "PostToolUse key present" || fail "PostToolUse key missing"

  # commands reference run-hook.cmd
  python3 -c "
import json
d = json.load(open('$HOOKS_FILE'))
for hname, entries in d['hooks'].items():
    for entry in entries:
        for h in entry['hooks']:
            assert 'run-hook.cmd' in h['command'], f'{hname} missing run-hook.cmd'
print('ok')
" && pass "all 3 hooks reference run-hook.cmd" || fail "some hook missing run-hook.cmd"
fi

# ── 5. hooks-cursor.json ──────────────────────────────────────────────────────
echo ""
echo "=== 5. hooks-cursor.json ==="

CURSOR_FILE="$REPO_ROOT/hooks/hooks-cursor.json"
assert_file_exists "hooks/hooks-cursor.json exists" "$CURSOR_FILE"

if [[ -f "$CURSOR_FILE" ]]; then
  python3 -m json.tool "$CURSOR_FILE" > /dev/null 2>&1 && pass "hooks-cursor.json is valid JSON" || fail "hooks-cursor.json is NOT valid JSON"
  python3 -c "import json; d=json.load(open('$CURSOR_FILE')); assert 'sessionStart' in d['hooks']" && pass "hooks-cursor.json uses camelCase sessionStart" || fail "hooks-cursor.json missing camelCase sessionStart"
fi

# ── 6. 4 manifests parse and name == handsoff-licensed ───────────────────────
echo ""
echo "=== 6. Plugin manifests ==="

check_json_name() {
  local label="$1" path="$2"
  assert_file_exists "$label exists" "$path"
  if [[ -f "$path" ]]; then
    python3 -m json.tool "$path" > /dev/null 2>&1 && pass "$label is valid JSON" || fail "$label is NOT valid JSON"
    NAME="$(python3 -c "import json; d=json.load(open('$path')); print(d.get('name',''))")"
    assert_eq "$label name == handsoff-licensed" "handsoff-licensed" "$NAME"
  fi
}

check_json_name ".claude-plugin/plugin.json"     "$REPO_ROOT/.claude-plugin/plugin.json"
check_json_name ".claude-plugin/marketplace.json" "$REPO_ROOT/.claude-plugin/marketplace.json"
check_json_name ".cursor-plugin/plugin.json"      "$REPO_ROOT/.cursor-plugin/plugin.json"
check_json_name ".codex-plugin/plugin.json"       "$REPO_ROOT/.codex-plugin/plugin.json"

# .opencode handsoff.js — just check it exists (not JSON)
assert_file_exists ".opencode/plugins/handsoff.js exists" "$REPO_ROOT/.opencode/plugins/handsoff.js"

# ── 7. run-hook.cmd exists ────────────────────────────────────────────────────
echo ""
echo "=== 7. hooks/run-hook.cmd ==="
assert_file_exists "hooks/run-hook.cmd exists" "$REPO_ROOT/hooks/run-hook.cmd"

# ── Summary ───────────────────────────────────────────────────────────────────
echo ""
TOTAL=$((PASS + FAIL))
echo "Results: $PASS passed, $FAIL failed, $TOTAL total"
if [[ "$FAIL" -gt 0 ]]; then
  exit 1
else
  echo "ALL TESTS PASSED"
  exit 0
fi
