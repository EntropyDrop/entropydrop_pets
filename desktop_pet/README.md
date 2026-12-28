# EntropyDrop Pets for macOS

The Swift client keeps the original bundle ID and preference keys so existing pet designs and settings remain available. The workshop shares the frontend's dog and cat editor. Changes sync to the transparent window with independent saves for each species.

After preparing the [offline bundle](../README.md#reproducible-build), run these commands from the repository root.

```sh
bash desktop_pet/build.sh
npm run test:native -- "$PWD/desktop_pet/build/EntropyDropPets.app/Contents/Resources/web"
open desktop_pet/build/EntropyDropPets.app
```

Set `MAC_ARCHS="arm64 x86_64"` for a universal build. The default targets the current Mac. After signing and verification the packaging script swaps bundles on the same APFS volume and archives the previous build under `desktop_pet/build/archive`. The app includes the [AGPLv3 license](../LICENSE) in `Contents/Resources/LICENSE`. Restart an existing client after rebuilding.

Double-click the pet to open the workshop. Right-click or use the paw icon to change species or breed, choose behavior and size, hide the window, adjust gravity and window docking, feed the pet or play fetch. A new menu selection invalidates delayed edits from older sessions.

WKWebView tests require a logged-in graphical session. They use isolated preferences, fake save dialogs and hidden windows. The hosted build checks both binary architectures and runs the trajectory tests independently.
