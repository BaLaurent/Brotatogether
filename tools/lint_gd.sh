#!/usr/bin/env bash
# Syntax-check every .gd under Pasha-Brotatogether/ and relay/ with gdparse (gdtoolkit 3).
# --baseline records the currently failing files; a normal run fails only on files outside it.
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
GDPARSE=.tools/venv/bin/gdparse
BASELINE=tools/gdparse_baseline.txt

failing=()
while IFS= read -r -d '' file; do
	if ! "$GDPARSE" "$file" >/dev/null 2>/tmp/gdparse.err; then
		failing+=("$file")
		if [ "${1:-}" != "--baseline" ]; then
			echo "== $file"
			grep -v -e pkg_resources -e 'import pkg_resources' /tmp/gdparse.err | head -20
		fi
	fi
done < <(find Pasha-Brotatogether relay -name '*.gd' -print0 2>/dev/null)

if [ "${1:-}" = "--baseline" ]; then
	printf '%s\n' "${failing[@]}" | sed '/^$/d' | sort > "$BASELINE"
	echo "baseline: $(wc -l < "$BASELINE") failing file(s) recorded in $BASELINE"
	exit 0
fi

new=0
for file in "${failing[@]}"; do
	if [ ! -f "$BASELINE" ] || ! grep -qxF "$file" "$BASELINE"; then
		echo "NEW FAILURE: $file"
		new=1
	fi
done
[ "$new" = 0 ] && echo "lint: ok (${#failing[@]} baseline failure(s))"
exit "$new"
