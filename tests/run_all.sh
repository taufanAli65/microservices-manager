#!/usr/bin/env bash
# MARS Automated Test Runner (Syntax Checks + All Test Suites)

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "=== 1. Bash Syntax Validation (bash -n) ==="
SYNTAX_ERRS=0
while IFS= read -r sh_file; do
    if ! bash -n "$sh_file"; then
        echo "  [FAIL] Syntax error in $sh_file"
        SYNTAX_ERRS=$((SYNTAX_ERRS + 1))
    fi
done < <(find "$ROOT_DIR" -not -path '*/.git/*' -type f -name "*.sh" | sort)

if [ "$SYNTAX_ERRS" -ne 0 ]; then
    echo "Syntax validation failed ($SYNTAX_ERRS file(s))."
    exit 1
fi
echo "  [PASS] All shell scripts passed bash -n"
echo ""

TOTAL_FAILURES=0
for suite in \
    "$SCRIPT_DIR/test_config_and_branch.sh" \
    "$SCRIPT_DIR/test_graph.sh" \
    "$SCRIPT_DIR/test_agent.sh" \
    "$SCRIPT_DIR/test_nested_and_sync.sh" \
    "$SCRIPT_DIR/test_url_rules.sh"; do
    if ! bash "$suite"; then
        TOTAL_FAILURES=$((TOTAL_FAILURES + 1))
    fi
    echo ""
done

if [ "$TOTAL_FAILURES" -ne 0 ]; then
    echo "FAILED: $TOTAL_FAILURES suite(s) failed."
    exit 1
fi

echo "ALL MARS TEST SUITES PASSED!"
