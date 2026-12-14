#!/bin/sh
# Runs every spec file of this checkout, one busted run per file as upstream's CI does, and the same specs of the
# official release this version is based on, checked out in OFFICIAL_DIR (the workflow checks out v<VERSION without
# -mcp.N> from the upstream repository there). Fails when a
# spec file fails here but not in the official release, or fails here with more failures and errors than there: the
# official releases sometimes ship with failing specs, which must not block ours.
set -eu
: "${OFFICIAL_DIR:?}"
here=$PWD
official=$(cd "$OFFICIAL_DIR" && pwd)
work="${RUNNER_TEMP:-/tmp}/mcp-specs"
rm -rf "$work"
mkdir -p "$work"

# run_specs <checkout> <results file>: one line per spec file, "spec|ok or fail|busted's counts".
run_specs() {
	(
		cd "$1"
		for spec in $(find spec/System -name '*_spec.lua' | sort); do
			echo "::group::$2 $spec"
			if busted --lua=luajit "../$spec" > "$work/out.txt" 2>&1; then status=ok; else status=fail; fi
			cat "$work/out.txt"
			counts=$(grep -E '^[0-9]+ success' "$work/out.txt" | tail -n 1 | sed 's/ : .*//')
			echo "$spec|$status|${counts:-no result}" >> "$work/$2.txt"
			echo "::endgroup::"
		done
	)
}

run_specs "$official" official
run_specs "$here" branch

awk -F'|' '
	function bad(counts, a) { if (counts == "no result") return 1e9; split(counts, a, " "); return a[4] + a[7] }
	NR == FNR { status[$1] = $2; counts[$1] = $3; next }
	$2 == "fail" {
		if (status[$1] == "fail" && bad($3) <= bad(counts[$1])) {
			print "::warning::" $1 " also fails in the official release: " $3 " (official: " counts[$1] ")"
		} else {
			print "::error::" $1 " fails here but not as much in the official release: " $3 " (official: " (($1 in counts) ? counts[$1] : "no such spec") ")"
			failed++
		}
	}
	END { exit failed > 0 }
' "$work/official.txt" "$work/branch.txt"
echo "No spec fails here that does not fail in the official release."
