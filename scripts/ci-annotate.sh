#!/usr/bin/env bash
# Usage: scripts/ci-annotate.sh <log-file> <label>
#
# Re-emits the error lines of a failed CI step as GitHub check-run
# annotations, so a reader who cannot download the raw job log (ClaudeBox's
# egress allowlist blocks the Actions log host) can still see why a step
# failed with `gh api repos/<owner>/<repo>/check-runs/<job-id>/annotations`.
# GitHub keeps at most 10 error annotations per step, so lines are packed
# 15 to an annotation (up to 150 lines). Never fails the step itself.
set -u
LOG="${1:?log file}"
LABEL="${2:-step}"
[ -f "$LOG" ] || exit 0

PATTERN='error:|error -|fatal error|Fatal error|✘|failed|FAILED|Undefined symbol|cannot find|Expectation failed|XCTAssert'
LINES=$(grep -E "$PATTERN" "$LOG" | grep -vE '^\s*$' | awk '!seen[$0]++' | head -150)
[ -n "$LINES" ] || LINES=$(tail -40 "$LOG")

chunk=""
n=0
emit() {
    # Workflow-command escaping: % first, then CR/LF.
    local msg="${chunk//%/%25}"
    msg="${msg//$'\r'/%0D}"
    msg="${msg//$'\n'/%0A}"
    echo "::error title=${LABEL}::${msg}"
}
while IFS= read -r line; do
    chunk+="${line:0:400}"$'\n'
    n=$((n + 1))
    if [ "$n" -eq 15 ]; then
        emit
        chunk=""
        n=0
    fi
done <<< "$LINES"
[ -z "$chunk" ] || emit
exit 0
