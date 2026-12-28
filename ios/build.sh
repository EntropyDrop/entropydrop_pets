#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
stage="$(mktemp -d "$PWD/build/.stage.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
python3 ../scripts/web.py "$stage/web"
icons="$stage/Assets.xcassets/AppIcon.appiconset"
mkdir -p "$icons"
echo '{"info":{"version":1,"author":"xcode"}}' > "$stage/Assets.xcassets/Contents.json"
echo '{"images":[{"filename":"Paw.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"version":1,"author":"xcode"}}' > "$icons/Contents.json"
sips -z 1024 1024 ../assets/Paw.png --out "$icons/Paw.png" > /dev/null
mkdir -p Resources
for item in web Assets.xcassets; do
  if [[ -e "Resources/$item" ]]; then mv "Resources/$item" "$stage/old-$item"; fi
  mv "$stage/$item" Resources/
done
if [[ "${1:-}" == --prepare ]]; then exit 0; fi
for sdk in iphonesimulator iphoneos; do
  out="$stage/$sdk"
  xcodebuild -quiet -project EntropyDropPets.xcodeproj -target EntropyDropPets -configuration Release \
    -sdk "$sdk" CONFIGURATION_BUILD_DIR="$out" OBJROOT="$stage/obj-$sdk" \
    SYMROOT="$stage/products-$sdk" CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=NO build
  app="$out/EntropyDropPets.app"
  test -x "$app/EntropyDropPets"
  cmp ../LICENSE "$app/LICENSE"
  test "$(plutil -extract CFBundleDisplayName raw "$app/Info.plist")" = "EntropyDrop Pets"
  python3 ../scripts/web.py --check "$app/web"
  if [[ "$sdk" == iphonesimulator ]]; then
    codesign --force --sign - "$app"
    codesign --verify --strict "$app"
    name=EntropyDropPets-iOS-Simulator
  else
    name=EntropyDropPets-iPhone-unsigned
  fi
  ditto -c -k --keepParent "$app" "$stage/$name.zip"
  mv "$stage/$name.zip" build/
done
