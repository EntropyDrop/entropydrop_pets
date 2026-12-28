#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
stage="$(mktemp -d "${TMPDIR:-/tmp}/entropydrop-pets-tests.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
from=desktop_pet/macos
tests=desktop_pet/tests
swift=(swiftc -swift-version 5 -warnings-as-errors)
"${swift[@]}" -O "$from/FetchRound.swift" "$tests/FetchTests.swift" -o "$stage/fetch"
"$stage/fetch"

# Exercise the built JS, scheme handler and both real WKWebView bridges.
# Keep the user's .app, open windows, preferences and files out of the test.
if [[ $# -gt 0 ]]; then
  assets="$1"
else
  assets="$stage/web"
  python3 scripts/web.py "$assets"
fi
python3 scripts/web.py --check "$assets"
"${swift[@]}" apple/*.swift "$tests/WorkshopTests.swift" -o "$stage/workshop"
"$stage/workshop" "$assets"
"${swift[@]}" apple/SchemeHandler.swift "$from"/{FetchRound,PetProjection,PetWindow}.swift "$tests/PetTests.swift" -o "$stage/pet"
"$stage/pet" "$assets"
