#!/usr/bin/env bash
# Exercise the delivered Simulator archive on a fresh device. Keep existing data intact.
set -euo pipefail
cd "$(dirname "$0")"
stage="$(mktemp -d)"
device=""
cleanup() {
  if [[ -n "$device" ]]; then
    xcrun simctl shutdown "$device" || true
    xcrun simctl delete "$device" || true
  fi
  rm -rf "$stage"
}
trap cleanup EXIT
ditto -x -k build/EntropyDropPets-iOS-Simulator.zip "$stage"
app="$stage/EntropyDropPets.app"
bundle="$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")"
test "$bundle" = com.entropydrop.pets
codesign --verify --strict "$app"
model="$(xcrun simctl list devices available --json | python3 -c '
import json, sys
phones = [(runtime, d["deviceTypeIdentifier"])
          for runtime, devices in json.load(sys.stdin)["devices"].items()
          if ".iOS-" in runtime for d in devices if d["name"].startswith("iPhone")]
if not phones:
    sys.exit("No iPhone runtime installed")
runtime, model = max(phones, key=lambda p: tuple(map(int, p[0].split(".iOS-")[1].split("-"))))
print(runtime, model)
')"
read -r runtime type_id <<< "$model"
device="$(xcrun simctl create "EntropyDrop Pets test" "$type_id" "$runtime")"
echo "Testing $type_id on $runtime"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
data="$(xcrun simctl get_app_container "$device" "$bundle" data)"
for step in save restore; do
  SIMCTL_CHILD_ENTROPYDROP_PETS_TEST="$step" xcrun simctl launch "$device" "$bundle"
  result="$data/tmp/workshop-$step.txt"
  for attempt in {1..75}; do
    if [[ -s "$result" ]]; then break; fi
    sleep 1
  done
  echo "Workshop $step"
  grep '^PASS /pet/cat ' "$result" || { cat "$result"; exit 1; }
  # Allow the preference daemon to flush and the first animated frame to draw.
  sleep 2
  if [[ "$step" == restore ]]; then
    xcrun simctl io "$device" screenshot build/iPhone.png
  fi
  xcrun simctl terminate "$device" "$bundle"
done
