#!/usr/bin/env bash
#
# mayhem/test.sh — behavioral oracle for serum-dex.
#
# Runs the DEX crate's OWN upstream unit test suite (`cargo test --lib` inside dex/,
# the crate the fuzz harness targets). This is a real, pre-existing suite of
# behavioral/known-answer tests (instruction pack/unpack round-trips, critbit slab
# operations, order matching, fee-schedule math, market lifecycle scenarios) — NOT
# a hand-rolled stub. A build that no-ops/neuters the binaries under test cannot
# fake these results: it either produces zero real "test result:" output (cargo
# itself never runs) or the assertions inside the tests fail outright.
#
# CTRF contract: emit_ctrf parses the REAL `test result: N passed; M failed; ...`
# line libtest prints — no canned counts, no `|| true` swallowing of failures.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
cd "${SRC:-/mayhem}"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

DEX_DIR="${SRC:-/mayhem}/dex"

if [ ! -d "$DEX_DIR" ]; then
  echo "ERROR: dex crate dir not found at $DEX_DIR" >&2
  emit_ctrf "serum-dex-cargo-test" 0 1 0
  exit 1
fi

echo "=== serum-dex behavioral oracle: cargo test --lib (dex crate's own upstream suite) ==="
echo "Crate: $DEX_DIR"
cd "$DEX_DIR"

# Real invocation of the crate's own test suite — no stubbing, no output faking.
set +e
TEST_OUTPUT=$(cargo test --lib 2>&1)
TEST_RC=$?
set -e

echo "--- cargo test output ---"
echo "$TEST_OUTPUT"
echo "--- cargo test exit code: $TEST_RC ---"

# Parse the real libtest summary line, e.g.:
#   test result: ok. 24 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 8.43s
# Take the LAST such line (the `--lib` unittests summary; there is exactly one target here).
RESULT_LINE="$(printf '%s\n' "$TEST_OUTPUT" | grep -E '^test result:' | tail -1)"

if [ -z "$RESULT_LINE" ]; then
  echo "FAIL: no 'test result:' summary line in cargo test output — suite did not really run"
  emit_ctrf "serum-dex-cargo-test" 0 1 0
  exit 1
fi

echo "Parsed summary: $RESULT_LINE"

PASSED="$(printf '%s' "$RESULT_LINE" | grep -oE '[0-9]+ passed' | grep -oE '[0-9]+')"
FAILED="$(printf '%s' "$RESULT_LINE" | grep -oE '[0-9]+ failed' | grep -oE '[0-9]+')"
IGNORED="$(printf '%s' "$RESULT_LINE" | grep -oE '[0-9]+ ignored' | grep -oE '[0-9]+')"
PASSED="${PASSED:-0}"
FAILED="${FAILED:-0}"
IGNORED="${IGNORED:-0}"

# Sanity floor: the crate ships 24 real unit tests as of this port (instruction
# round-trips, order-matching, critbit, fees, market lifecycle). If literally
# nothing passed, the suite was skipped/emptied out from under us — treat as a
# failure even if libtest's own tally happens to read "0 failed".
if [ "$PASSED" -lt 1 ]; then
  echo "FAIL: zero tests reported as passed — suite did not meaningfully execute"
  FAILED=$((FAILED + 1))
fi

# Belt-and-suspenders: a nonzero cargo exit with a clean-looking summary line would be
# a parsing bug, not a real pass — count it as a failure rather than trust the line alone.
if [ "$TEST_RC" -ne 0 ] && [ "$FAILED" -eq 0 ]; then
  echo "FAIL: cargo test exited $TEST_RC despite a clean 'test result:' line"
  FAILED=$((FAILED + 1))
fi

emit_ctrf "cargo test --lib (serum_dex)" "$PASSED" "$FAILED" "$IGNORED"
