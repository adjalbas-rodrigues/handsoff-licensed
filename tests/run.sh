#!/usr/bin/env bash
# Test runner: executes every tests/test_*.sh, aggregates pass/fail.
set -u
TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"

total=0
failed=0
files=0

for t in "$TESTS_DIR"/test_*.sh; do
  [ -e "$t" ] || continue
  files=$((files + 1))
  printf '\n=== %s ===\n' "$(basename "$t")"
  out="$(bash "$t" 2>&1)"
  printf '%s\n' "$out"
  # Parse the trailing summary line "N run, M failed".
  line="$(printf '%s\n' "$out" | grep -E '^[0-9]+ run, [0-9]+ failed$' | tail -1)"
  if [ -z "$line" ]; then
    printf 'FAIL %s -- no summary line (crashed?)\n' "$(basename "$t")"
    failed=$((failed + 1))
    continue
  fi
  run="${line%% run,*}"
  rest="${line#*run, }"
  fl="${rest%% failed}"
  total=$((total + run))
  failed=$((failed + fl))
done

printf '\n========================================\n'
printf 'TOTAL: %d assertions across %d files, %d failed\n' "$total" "$files" "$failed"
[ "$failed" -eq 0 ]
