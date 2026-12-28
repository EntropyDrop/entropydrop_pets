#!/usr/bin/env bash
# Pure Android SDK build, no Gradle/plugin repository or Play services required.
set -euo pipefail
cd "$(dirname "$0")"
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
if [[ -z "${JAVA_HOME:-}" && -d "/Applications/Android Studio.app" ]]; then
  export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
fi
if [[ -n "${JAVA_HOME:-}" ]]; then export PATH="$JAVA_HOME/bin:$PATH"; fi
tools="$sdk/build-tools/${BUILD_TOOLS:-35.0.0}"
jar="$sdk/platforms/android-36/android.jar"
test -s "$jar" && test -x "$tools/aapt2" || { echo "Install platforms;android-36 and build-tools;35.0.0" >&2; exit 1; }
mkdir -p build
work="$(mktemp -d "$PWD/build/.stage.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
python3 ../scripts/web.py "$work/web"
mkdir "$work/classes"
"$tools/aapt2" compile --dir res -o "$work/resources.zip"
"$tools/aapt2" link -I "$jar" --manifest AndroidManifest.xml -A "$work/web" \
  -o "$work/base.apk" "$work/resources.zip"
javac -encoding UTF-8 --release 8 -classpath "$jar" -d "$work/classes" src/com/entropydrop/pets/*.java
"$tools/d8" --lib "$jar" --min-api 26 --output "$work" "$work"/classes/com/entropydrop/pets/*.class
mkdir "$work/assets"
cp ../LICENSE "$work/assets/LICENSE"
(cd "$work"; zip -q -0 base.apk classes.dex assets/LICENSE)
"$tools/zipalign" -f 4 "$work/base.apk" "$work/aligned.apk"
if [[ -z "${PET_ANDROID_KEYSTORE:-}" ]]; then
  PET_ANDROID_KEYSTORE="$PWD/build/debug.keystore"
  export PET_ANDROID_STORE_PASS=android PET_ANDROID_KEY_PASS=android PET_ANDROID_ALIAS=androiddebugkey
  if [[ ! -f "$PET_ANDROID_KEYSTORE" ]]; then
    keytool -genkeypair -keystore "$PET_ANDROID_KEYSTORE" -alias "$PET_ANDROID_ALIAS" \
      -keyalg RSA -keysize 2048 -validity 10000 -dname 'CN=Android Debug,O=Android,C=US' \
      -storepass:env PET_ANDROID_STORE_PASS -keypass:env PET_ANDROID_KEY_PASS
  fi
  output=EntropyDropPets-debug.apk
else
  output=EntropyDropPets-release.apk
fi
"$tools/apksigner" sign --ks "$PET_ANDROID_KEYSTORE" --ks-key-alias "$PET_ANDROID_ALIAS" \
  --ks-pass env:PET_ANDROID_STORE_PASS --key-pass env:PET_ANDROID_KEY_PASS \
  --out "$work/$output" "$work/aligned.apk"
"$tools/apksigner" verify --verbose "$work/$output"
mv "$work/$output" "build/$output"
echo "Created android/build/$output"
