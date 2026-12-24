# Releasing Pocket NAS

No keys, keystores, passwords, API keys, or real Apple team IDs belong in this repo. Values shown as `CHANGE_ME`, `YOUR_TEAM_ID`, or `/path/to/...` are placeholders; keep the real files local and gitignored.

## 1. Server binary with the web UI embedded

Build the web UI first, then build the Rust server. When `web/dist/index.html` exists, `server/build.rs` enables `rust-embed` and the server binary serves the bundled UI from inside the executable.

```bash
cd web
npm ci
npm run build

cd ../server
cargo build --release
```

The binary is `server/target/release/pocket-nas-server` (`pocket-nas-server.exe` on Windows). If the server was already compiled before the web UI was built, force a rebuild of the crate so the assets are embedded:

```bash
cd server
cargo clean -p pocket-nas-server
cargo build --release
```

Run it with `POCKET_NAS_BIND` (default `0.0.0.0:8787`) and `POCKET_NAS_DATA_DIR` (default `data` next to the binary). Copy only the binary to another machine; it does not need `web/dist` at runtime.

## 2. Android release (AAB)

Create a release keystore once. Keep the `.jks` file and passwords out of git (`client/android/key.properties`, `*.jks`, and `*.keystore` are ignored).

```bash
keytool -genkeypair -v \
  -keystore client/android/upload-keystore.jks \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -alias pocket-nas
```

Create `client/android/key.properties` with your real values:

```properties
storePassword=CHANGE_ME
keyPassword=CHANGE_ME
keyAlias=pocket-nas
storeFile=upload-keystore.jks
```

`storeFile` is resolved relative to `client/android/` unless it is an absolute path. Then build the app bundle:

```bash
cd client
flutter pub get
flutter build appbundle --release
```

Output: `client/build/app/outputs/bundle/release/app-release.aab`.

If `client/android/key.properties` is missing (fresh clone or CI), Gradle prints a warning and signs the release build with the debug key so builds still succeed. Do not upload a debug-signed bundle to Google Play. The application ID is `dev.pocketnas.app`; change it in `client/android/app/build.gradle.kts` if you publish under a different ID.

## 3. iOS release (TestFlight)

Signing needs your own Apple Developer team and a registered bundle ID (`dev.pocketnas.app`, or your own ID in `client/ios/Runner.xcodeproj`). The project intentionally contains no team ID.

1. Open the workspace and select the `Runner` target under **Signing & Capabilities**:

   ```bash
   cd client
   flutter pub get
   open ios/Runner.xcworkspace
   ```

   Choose your Team, enable **Automatically manage signing**, and pick or register the bundle ID. Xcode writes `DEVELOPMENT_TEAM` into `Runner.xcodeproj/project.pbxproj`; do not commit your real team ID, or add it only in your local checkout.

2. Build and export the IPA (increment the build number for each upload):

   ```bash
   flutter build ipa --release --build-number 1
   ```

   Output: `build/ios/ipa/*.ipa` (and `build/ios/archive/Runner.xcarchive`).

3. Upload to App Store Connect / TestFlight with Xcode Organizer (**Window → Organizer → Distribute App → App Store Connect → Upload**) or Transporter. With an App Store Connect API key instead:

   ```bash
   xcrun altool --upload-app \
     -f build/ios/ipa/*.ipa \
     -t ios \
     --apiKey "$ASC_KEY_ID" \
     --apiIssuer "$ASC_ISSUER_ID"
   ```

   The API key `.p8` lives in your local `~/.appstoreconnect/private_keys/` directory, never in the repo. The app is already configured for LAN HTTP (`NSAllowsLocalNetworking`) and local network permission (`NSLocalNetworkUsageDescription`).

## 4. macOS release (notarized)

Signing and notarization need your Apple Developer team, a **Developer ID Application** certificate in your login keychain, and notarization credentials. Keep all of these local; no team ID is in the repo.

1. Open the workspace, select the `Runner` target, and under **Signing & Capabilities** choose your Team and the **Developer ID Application** certificate. Make sure the Release configuration uses the hardened runtime (already set in the project) and the sandbox entitlements in `client/macos/Runner/Release.entitlements`.

   ```bash
   cd client
   flutter pub get
   open macos/Runner.xcworkspace
   ```

2. Build the release app:

   ```bash
   flutter build macos --release
   ```

   Output: `build/macos/Build/Products/Release/Pocket NAS.app`.

3. Create a disk image, sign it, notarize it, and staple the ticket:

   ```bash
   mkdir -p build/macos
   hdiutil create -volname "Pocket NAS" \
     -srcfolder "build/macos/Build/Products/Release/Pocket NAS.app" \
     -ov -format UDZO build/macos/PocketNAS.dmg

   codesign --force --timestamp \
     --sign "Developer ID Application: Your Name (YOUR_TEAM_ID)" \
     build/macos/PocketNAS.dmg

   xcrun notarytool store-credentials "pocket-nas-notary" \
     --apple-id "YOUR_APPLE_ID" \
     --team-id "YOUR_TEAM_ID" \
     --password "YOUR_APP_SPECIFIC_PASSWORD"

   xcrun notarytool submit build/macos/PocketNAS.dmg \
     --keychain-profile "pocket-nas-notary" --wait

   xcrun stapler staple build/macos/PocketNAS.dmg
   ```

4. Verify the result:

   ```bash
   spctl -a -vv -t open --context context:primary-signature build/macos/PocketNAS.dmg
   ```

The `pocket-nas-notary` keychain profile and app-specific password stay on your machine; they are not repo files.
