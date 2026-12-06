#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/custocub-tests.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT

sources=()
while IFS= read -r -d '' source; do
  sources+=("$source")
done < <(find Custocub -name '*.swift' ! -name CustocubApp.swift -print0)

xcrun swiftc -swift-version 6 -strict-concurrency=complete \
  -target "$(uname -m)-apple-macos15.0" \
  Tests/RegressionChecks.swift "${sources[@]}" -o "$test_dir/regression-checks"
"$test_dir/regression-checks" "$test_dir"
