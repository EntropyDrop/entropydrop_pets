#!/usr/bin/env bash
# Launch the signed binary so that menu construction and NSApplication startup
# are exercised in addition to isolated WKWebView and motion tests.
set -euo pipefail
cd "$(dirname "$0")/../.."
app="$PWD/desktop_pet/build/EntropyDropPets.app"
plist="$app/Contents/Info.plist"
test "$(plutil -extract CFBundleDisplayName raw "$plist")" = "EntropyDrop Pets"
test "$(plutil -extract CFBundleExecutable raw "$plist")" = "EntropyDropPets"
test "$(plutil -extract CFBundleIdentifier raw "$plist")" = "com.voxelpup.desktop-pet"
cmp LICENSE "$app/Contents/Resources/LICENSE"
log="$(mktemp)"
"$app/Contents/MacOS/EntropyDropPets" 2>"$log" &
test_pid=$!
finish() {
  cat "$log"
  if kill -0 "$test_pid" 2>/dev/null; then kill -TERM "$test_pid" || true; fi
  wait "$test_pid" 2>/dev/null || true
  rm -f "$log"
}
trap finish EXIT
marker='WebGL petReady!'
# Hosted macOS VMs may not expose a WebGL-capable GPU.
if [[ "${1:-}" == --native-only ]]; then marker='native window and menu ready'; fi
for attempt in {1..100}; do
  kill -0 "$test_pid" 2>/dev/null || exit 1
  if grep -Fq "$marker" "$log"; then
    sleep 1
    kill -0 "$test_pid"
    exit 0
  fi
  sleep 0.2
done
echo 'EntropyDrop Pets did not finish launching' >&2
exit 1
