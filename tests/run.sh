#!/bin/bash
# Run every tests/*.swift. Used by CI and the release workflow.
# A test that needs app code starts with a line like:
#   // sources: Scan.swift Prefs.swift
# It is then compiled with those files (as a library, so the test needs @main).
# Without that line the test is a standalone script.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
fail=0
for t in tests/*.swift; do
    name=$(basename "$t" .swift)
    srcs=$(sed -n '1s|^// sources:||p' "$t")
    if [[ -n $srcs ]]; then
        # shellcheck disable=SC2086
        swiftc -parse-as-library $srcs "$t" -o "$out/$name"
    else
        swiftc "$t" -o "$out/$name"
    fi
    if "$out/$name"; then echo "PASS $name"; else echo "FAIL $name"; fail=1; fi
done
exit $fail
