#!/usr/bin/env bash
# Runs InkWell tests, each with a throwaway APPDATA.
# Usage (Git Bash): tools/run_tests.sh <godot-executable>
set -u
cd "$(dirname "$0")/.."
GODOT="${1:-${GODOT_EXE:-godot}}"
pass=0; fail=0
for test in tests/*_smoke_test.gd; do
	sandbox="$(mktemp -d)"; appdata="$sandbox"
	command -v cygpath > /dev/null 2>&1 && appdata="$(cygpath -w "$sandbox")"
	if APPDATA="$appdata" timeout 120 "$GODOT" --headless --path . -s "res://$test" > "$sandbox/log.txt" 2>&1 \
		&& ! grep -qE '^[[:space:]]*(SCRIPT ERROR|ERROR):' "$sandbox/log.txt"; then
		# (same rule as CI's tools/desktop_ci.py: any ERROR line fails, incl. nodes/resources leaked at exit)
		echo "PASS $test"; pass=$((pass + 1))
	else
		echo "FAIL $test"; grep -m 5 "SCRIPT ERROR\|ERROR:" "$sandbox/log.txt" | sed 's/^/    /'; fail=$((fail + 1))
	fi
	rm -rf "$sandbox"
done
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
