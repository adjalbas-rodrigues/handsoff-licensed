#!/usr/bin/env bash
# Shared test harness for loader-hooks tests.
# Provides:
#   - REPO_ROOT: absolute path to the worktree root
#   - mktmphome / cleanup: isolated $HOME + queue dir per test
#   - mkcurl: install a `curl` PATH shim driven by env fixtures
#   - assert helpers
#
# NEVER hits the real network: the curl shim is placed earlier in PATH.

set -u

# Resolve repo root relative to this file (tests/helpers/harness.sh -> ../../).
HARNESS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
REPO_ROOT="$(cd "${HARNESS_DIR}/../.." && pwd)"

# --- assertion accounting ----------------------------------------------------
_TESTS_RUN=0
_TESTS_FAIL=0
_CUR_TEST=""

it() { _CUR_TEST="$1"; }

pass() { _TESTS_RUN=$((_TESTS_RUN + 1)); printf 'ok   %s\n' "$_CUR_TEST"; }
fail() {
  _TESTS_RUN=$((_TESTS_RUN + 1))
  _TESTS_FAIL=$((_TESTS_FAIL + 1))
  printf 'FAIL %s -- %s\n' "$_CUR_TEST" "$1"
}

assert_eq() {
  # assert_eq <expected> <actual> [msg]
  if [ "$1" = "$2" ]; then pass; else fail "${3:-} expected=[$1] actual=[$2]"; fi
}
assert_contains() {
  # assert_contains <haystack> <needle> [msg]
  case "$1" in
    *"$2"*) pass ;;
    *) fail "${3:-} needle=[$2] not in haystack" ;;
  esac
}
assert_not_contains() {
  case "$1" in
    *"$2"*) fail "${3:-} needle=[$2] unexpectedly present" ;;
    *) pass ;;
  esac
}
assert_file_exists() {
  if [ -e "$1" ]; then pass; else fail "${2:-} file missing: $1"; fi
}
assert_file_missing() {
  if [ ! -e "$1" ]; then pass; else fail "${2:-} file present: $1"; fi
}

summary() {
  printf -- '---\n%d run, %d failed\n' "$_TESTS_RUN" "$_TESTS_FAIL"
  [ "$_TESTS_FAIL" -eq 0 ]
}

# --- isolated environment ----------------------------------------------------
mktmphome() {
  TMPHOME="$(mktemp -d "${TMPDIR:-/tmp}/lh_home.XXXXXX")"
  export HOME="$TMPHOME"
  export HANDSOFF_QUEUE_DIR="$TMPHOME/.handsoff/queue"
  mkdir -p "$HANDSOFF_QUEUE_DIR"
}

cleanup() {
  [ -n "${TMPHOME:-}" ] && [ -d "$TMPHOME" ] && chmod -R u+rwx "$TMPHOME" 2>/dev/null
  [ -n "${TMPHOME:-}" ] && rm -rf "$TMPHOME" 2>/dev/null
  [ -n "${SHIMDIR:-}" ] && rm -rf "$SHIMDIR" 2>/dev/null
}

# --- curl shim ---------------------------------------------------------------
# Installs a fake `curl` earlier in PATH. Behaviour controlled by env vars read
# at call time by the shim:
#   MOCK_CURL_CODE  -> HTTP status the shim should simulate (default 200)
#   MOCK_CURL_OUT   -> stdout body the shim echoes (the response payload)
#   MOCK_CURL_SLEEP -> seconds to sleep (to simulate timeout / slow backend)
#   MOCK_CURL_LOG   -> file the shim appends its received args/stdin to
# The shim honours -f (fail on HTTP error): non-2xx => exit 22 (curl's code).
mkcurl() {
  SHIMDIR="$(mktemp -d "${TMPDIR:-/tmp}/lh_shim.XXXXXX")"
  cat > "$SHIMDIR/curl" <<'SHIM'
#!/usr/bin/env bash
code="${MOCK_CURL_CODE:-200}"
sleep_for="${MOCK_CURL_SLEEP:-0}"
log="${MOCK_CURL_LOG:-}"

# Capture invocation for assertions.
if [ -n "$log" ]; then
  printf 'ARGS: %s\n' "$*" >>"$log"
  # If a request body file or inline data is present, log it.
  prev=""
  for a in "$@"; do
    case "$prev" in
      -d|--data|--data-binary|--data-raw)
        if [ "${a#@}" != "$a" ]; then
          printf 'BODYFILE: %s\n' "${a#@}" >>"$log"
          cat "${a#@}" >>"$log" 2>/dev/null
          printf '\n' >>"$log"
        else
          printf 'BODY: %s\n' "$a" >>"$log"
        fi
        ;;
    esac
    prev="$a"
  done
fi

# Honour --max-time by treating an oversized sleep as a curl timeout (exit 28),
# but only sleep up to max-time so the test's wall clock stays bounded.
maxtime=""
prev=""
for a in "$@"; do
  case "$prev" in --max-time) maxtime="$a" ;; esac
  prev="$a"
done

if [ "$sleep_for" != "0" ]; then
  if [ -n "$maxtime" ]; then
    # Sleep the smaller of requested-sleep and max-time, then emulate timeout.
    s="$sleep_for"
    awk "BEGIN{exit !($sleep_for > $maxtime)}" && s="$maxtime"
    sleep "$s" 2>/dev/null
    if awk "BEGIN{exit !($sleep_for > $maxtime)}"; then
      exit 28   # CURLE_OPERATION_TIMEDOUT
    fi
  else
    sleep "$sleep_for" 2>/dev/null
  fi
fi

# Emit body, then signal failure code if -f and non-2xx.
[ -n "${MOCK_CURL_OUT:-}" ] && printf '%s' "$MOCK_CURL_OUT"

has_f=0
for a in "$@"; do
  case "$a" in -*f*) has_f=1 ;; esac
done
if [ "$has_f" = "1" ]; then
  case "$code" in 2*) : ;; *) exit 22 ;; esac
fi
exit 0
SHIM
  chmod +x "$SHIMDIR/curl"
  export PATH="$SHIMDIR:$PATH"
}
