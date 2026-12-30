# EntropyDrop Pets

Create a voxel dog or cat, sample coat colors from a photo, and watch your pet play. On macOS and Windows, your pet can walk across the desktop. On Android, it stays in the app. iOS development is paused.

The workshop runs offline. Photos stay on your device. Save a project as JSON to edit it on another device, or export an animated GLB for a 3D scene.

This repository contains the native clients and build scripts. The [workshop and rendering engine](https://github.com/EntropyDrop/entropydrop_frontend) are built from the revision in [frontend.lock](frontend.lock).

| Platform | Client | GitHub Actions artifact |
| --- | --- | --- |
| macOS 13+ | Swift, AppKit and WKWebView. Transparent pet, window ledges, feeding, fetch, tray and workshop | EntropyDropPets-macOS, universal app with an ad hoc signature |
| iPhone, iOS 16+ (paused) | Swift, UIKit and WKWebView. In-app workshop, local saves and Files picker | EntropyDropPets-iOS, manual builds only |
| Android 8+ with a current WebView | Java WebView. In-app workshop and document picker, no network or storage permission | EntropyDropPets-Android, test-signed APK |
| Windows x64 | Electron. Workshop, transparent pet, dragging, click-through, walking, motion menu and tray | EntropyDropPets-Windows-x64, portable directory with EntropyDropPets.exe |

### Moving existing pets

The macOS client keeps its original preferences. Windows reuses the previous save directory if it has a pet and the new directory does not. The mobile clients now use `com.entropydrop.pets`. If you have a previous test build under a different app ID, export each design to JSON before uninstalling it and import the files in EntropyDrop Pets.

## Android development and automation

The [React Native development app](rn/) loads the verified workshop in Android System WebView on the official Android Emulator. It runs in Expo Go 55.0.7 with React Native 0.83.10 and WebView 13.16.0. The separate [Java APK](android/) keeps its offline assets and Android document picker.

Use macOS or Linux with virtualization, Node 24, Python 3, curl and the frontend dependencies described below. In Android Studio's SDK Manager, install Android Emulator, Android SDK Platform-Tools and a Google APIs or Google Play system image for API 36 matching your CPU. Set `ANDROID_HOME` if the SDK is outside its default location. Linux also needs access to KVM.

```sh
npm run android:setup
npm run test:android
```

Run `npm run dev:android` for an interactive emulator and stop with Ctrl+C. The first launch downloads the [official Expo Go APK](https://github.com/expo/expo-go-releases/releases/tag/Expo-Go-55.0.7) and checks its SHA-256 before installation. You do not need a login or API key. The default commands rebuild the sibling frontend. To exercise a frozen build instead, set `PET_WEB_DIR` to the directory containing its verified manifest. Restart after changing the frontend.

- The launcher creates `PetsTest` under `build/android-test/avd`, uses emulator port 5570 and forwards loopback ports 8136 and 8137 over ADB. It checks the AVD path before interacting with a device. Use `PET_ANDROID_GPU=swiftshader_indirect` if the host GPU cannot render WebGL2.
- Test and interactive saves have separate names in the Android app directory. On Macs with limited disk space, the emulator uses temporary data. Saves survive restarting the app within that session. Export your work before closing the emulator. Interactive exports are copied to `build/android-test/dev-exports/`.
- The test locates controls in the WebView and taps them through Android. It checks WebGL2, edits an orange tabby, waits for the save reply, force-stops Expo Go and verifies the edit in a new process. It compares screenshots of the moving pet, reads JSON and GLB files back from Android and checks the edited geometry, embedded textures and animation list against the workshop manifest.
- See `build/android-test/` for screenshots, `report.json`, `exports/` and the emulator log. The workflow uploads these results as `Android-workshop`. The test covers the development app's file bridge. The packaged application's system file picker needs a separate check.

### iOS development paused

Pushes, tags and pull requests build Android, macOS and Windows. Only a manual workflow run with `include_ios` selected adds the iOS build and simulator checks.

## Reproducible build

[GitHub Actions](.github/workflows/clients.yml) runs on code pushes, version tags and pull requests. It checks out the full public frontend SHA in [frontend.lock](frontend.lock), installs the engine and offline workshop from their own lockfiles, tests them in Chrome and uploads one bundle. Platform jobs consume that exact artifact. The workflow uses read-only permissions and requires no signing credentials.

To adopt a frontend update, put the tested 40-character commit ID in `frontend.lock` and push the change. A [manual run](https://github.com/EntropyDrop/entropydrop_pets/actions/workflows/clients.yml) can also test a candidate SHA. The job summary records the frontend revision and manifest digest. Download platform artifacts within 14 days.

For a clean local build, use Node 24, npm 10+, Git and Python 3.9+. Run these commands in Bash from the repository root.

```sh
git clone --no-checkout https://github.com/EntropyDrop/entropydrop_frontend.git build/frontend
git -C build/frontend checkout --detach "$(cat frontend.lock)"
npm ci --prefix build/frontend/packages/voxel-pet
npm ci --prefix build/frontend/apps/pet-native
npm --prefix build/frontend run build:pet-native
export PET_WEB_DIR="$PWD/build/frontend/apps/pet-native/dist"
python3 scripts/web.py --check "$PET_WEB_DIR"
```

For local development, unset `PET_WEB_DIR`. Each build then runs `npm run build:pet-native` in `../entropydrop_frontend` or `PET_FRONTEND` after the two npm installs above. The four packagers reject unexpected, missing or changed files and unsupported bridge versions. Only ship assets from a trusted source.

## Platform commands

- [macOS](desktop_pet/README.md) requires Swift and Command Line Tools. Run `npm run build:mac` and `npm run test:native`.
- iPhone (paused, manual only) builds require Xcode. Run `bash ios/build.sh` for both archives. To use a personal device, run `bash ios/build.sh --prepare`, open `ios/EntropyDropPets.xcodeproj`, select a development team and a bundle identifier that team owns, then run in Xcode. For Simulator, extract its separate archive and run `xcrun simctl install booted EntropyDropPets.app`. After building, `bash ios/smoke.sh` creates a temporary iPhone Simulator, switches to a cat, restarts the app, verifies the restored editor and saves a screenshot in `ios/build`.
- Android requires JDK 21, SDK platform 36 and build tools 35.0.0. Set `ANDROID_HOME` and run `bash android/build.sh`. Local debug keys stay under `android/build`. The test APK is written to `android/build/EntropyDropPets-debug.apk`. Hosted test keys are ephemeral. Back up designs to JSON before uninstalling an earlier build. For a stable signature set `PET_ANDROID_KEYSTORE`, `PET_ANDROID_ALIAS`, `PET_ANDROID_STORE_PASS` and `PET_ANDROID_KEY_PASS` outside the repository.
- Windows uses `npm ci --prefix windows --ignore-scripts`, `npm test` and `npm run build:windows`. Keep the complete `windows/build/EntropyDropPets-win32-x64` folder together. Double-click the pet to reopen the workshop. Use the tray to show a hidden pet or quit.

These builds are for testing. CI does not publish releases, submit to stores, notarize apps or use publisher certificates.

## License

The EntropyDrop Pets client source code is licensed under the [GNU Affero General Public License, version 3 only](LICENSE) (`AGPL-3.0-only`). Third-party components retain their own licenses.
