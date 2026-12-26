# Releasing Pocket NAS

No keys, keystores, passwords, API keys, or real Apple team IDs belong in this repo. Values shown as `CHANGE_ME`, `YOUR_TEAM_ID`, or `/path/to/...` are placeholders; keep the real files local and gitignored.

## Automated release (recommended)

One tag builds every download and publishes a GitHub Release. The workflow is [`.github/workflows/release.yml`](.github/workflows/release.yml).

### Cut a release

1. Make sure `main` is green in [CI](.github/workflows/ci.yml), and that [`CHANGELOG.md`](CHANGELOG.md) has the **Unreleased** section ready. Rename it to the version and date.
2. Tag the commit and push the tag:

   ```bash
   git switch main && git pull
   git tag v1.2.3
   git push origin v1.2.3
   ```

   Tags look like `v1.2.3`, or `v1.2.3-rc.1` for a pre-release (published as a GitHub pre-release). Anything else, such as `v1`, fails on purpose.
3. Watch **Actions > Release**. When every job is green, the release appears under **Releases** with generated notes, all the files and `SHA256SUMS`.
4. If a job fails, nothing is published. Fix the cause and re-run the failed jobs. If the release already exists, the files are replaced.

The version comes from the tag only. The workflow passes it to Flutter (`--build-name 1.2.3`, with the run number as `--build-number`) and to the Windows installer. It does not edit `Cargo.toml` or `pubspec.yaml`, so the numbers inside those files are not the release number.

### Dry run (no release)

**Actions > Release > Run workflow**, on any branch. It builds the same files but publishes nothing. Download them from the run page, under **Artifacts**: `pocket-nas-<version>-all-files` has everything, with checksums. The version looks like `1.0.0-dryrun.abc1234`. Use this to test changes to the workflow itself, or to try signing secrets.

### Files in a release

| File | What it is |
|---|---|
| `pocket-nas-setup-<v>-windows-x64.exe` | Windows installer (Inno Setup). Installs to Program Files, Start menu entry, optional "start when I sign in", optional firewall rule for private networks. The uninstaller never deletes user data |
| `pocket-nas-server-<v>-windows-x86_64.zip` | Server only, Windows, plus README and LICENSE |
| `pocket-nas-server-<v>-macos-universal.tar.gz` | Server only, macOS, Apple Silicon and Intel in one binary (ad-hoc signed) |
| `pocket-nas-server-<v>-linux-x86_64.tar.gz` | Server only, Linux, built on Ubuntu 22.04 |
| `pocket-nas-<v>-android.apk` and `.aab` | Android app. APK installs directly. AAB is for Google Play |
| `pocket-nas-<v>-android-debug-signed.apk` and `.aab` | Same, but built without signing secrets. Signed with the public debug key. Never publish to Google Play |
| `pocket-nas-<v>-ios.ipa` | iOS app, signed with your Apple account |
| `pocket-nas-<v>-ios-UNSIGNED.ipa` | iOS app with no signature. Must be re-signed by whoever installs it |
| `pocket-nas-<v>-macos.dmg` | macOS app, Developer ID signed, notarized and stapled |
| `pocket-nas-<v>-macos-NOT-NOTARIZED.dmg` | Developer ID signed, but notarization secrets were missing |
| `pocket-nas-<v>-macos-UNSIGNED.dmg` | macOS app with only an ad-hoc signature |
| `SHA256SUMS` | SHA-256 fingerprint of every other file |

The server archives, the Windows installer and the Windows `.exe` inside them are **not** code-signed. Windows SmartScreen warns about them. There is no Windows signing in the workflow yet.

User-facing explanations of which file to pick, and of the warnings people will see, are in [docs/downloads.md](docs/downloads.md).

### Secrets

The workflow works with **no secrets at all**. Add them under **Settings > Secrets and variables > Actions** to get signed files. Each platform is all-or-nothing: if only some of its secrets are set, the job fails with a message instead of quietly building something unsigned.

| Secret | Used for | What to put in it |
|---|---|---|
| `ANDROID_KEYSTORE_BASE64` | Android signing | Your release keystore, base64: `base64 -i upload-keystore.jks \| pbcopy` |
| `ANDROID_KEYSTORE_PASSWORD` | Android signing | The keystore password |
| `ANDROID_KEY_PASSWORD` | Android signing | The key password |
| `ANDROID_KEY_ALIAS` | Android signing | The key alias |
| `IOS_CERTIFICATE_P12_BASE64` | iOS signing | Your Apple Distribution (or Development) certificate exported as `.p12`, base64 |
| `IOS_CERTIFICATE_PASSWORD` | iOS signing | The password you set when exporting the `.p12` |
| `IOS_PROVISIONING_PROFILE_BASE64` | iOS signing | A provisioning profile for bundle ID `dev.pocketnas.app`, base64 |
| `IOS_TEAM_ID` | iOS signing | Your 10-character Apple team ID |
| `MACOS_CERTIFICATE_P12_BASE64` | macOS signing | Your **Developer ID Application** certificate as `.p12`, base64 |
| `MACOS_CERTIFICATE_PASSWORD` | macOS signing | The `.p12` password |
| `APPLE_ID` | macOS notarization | The Apple ID email used for notarization |
| `APPLE_APP_SPECIFIC_PASSWORD` | macOS notarization | An [app-specific password](https://support.apple.com/102654) for that Apple ID |
| `APPLE_TEAM_ID` | macOS notarization | Your Apple team ID |

There is also one optional repository **variable** (not a secret): `IOS_EXPORT_METHOD`, one of `ad-hoc` (default), `app-store`, `development` or `enterprise`.

What each combination gives you:

| Platform | No secrets | With secrets |
|---|---|---|
| Android | Builds, signed with the debug key, named `-debug-signed`, loud warning | Signed with your key |
| iOS | Unsigned `-UNSIGNED.ipa` | Signed `.ipa` for the chosen export method |
| macOS | Ad-hoc signed `-UNSIGNED.dmg` | With the two signing secrets: signed `-NOT-NOTARIZED.dmg`. With the notarization secrets too: signed, notarized and stapled `.dmg` |

Base64 on macOS or Linux: `base64 -i file | pbcopy` (macOS) or `base64 -w0 file` (Linux). Keep the original files out of the repo.

Warnings show up as yellow annotations on the run, in the job summary, and in the file names.

To use your own bundle ID for iOS, change it in `client/ios/Runner.xcodeproj` and in `IOS_BUNDLE_ID` at the top of the `ios` job, and use a profile for it.

### Verify a download

Download `SHA256SUMS` next to the files, then:

```bash
sha256sum -c SHA256SUMS --ignore-missing        # Linux
shasum -a 256 -c SHA256SUMS --ignore-missing    # macOS
```

```powershell
certutil -hashfile .\pocket-nas-setup-1.2.3-windows-x64.exe SHA256   # Windows, compare by eye
```

### What the workflow checks

- The web UI is built first, and every server job fails before compiling if `web/dist/index.html` is missing.
- Each server binary is started on a free port with a throwaway data folder, from an empty folder, and must answer `/healthz` and serve the web UI at `/`. A binary built without the embedded UI fails the job.
- The Windows installer is installed silently on the runner, the firewall rule and shortcut are checked, then it is uninstalled and the job fails if a file in `%APPDATA%\PocketNAS` was deleted.
- The `.ipa` and `.dmg` are opened and checked. The Android signature is printed and checked against the debug key.

### Not covered by the workflow

- Publishing to the App Store, TestFlight or Google Play. Use the manual steps below with the signed output.
- Windows code signing.
- Linux `.deb` or `.rpm` packages.

---

# Manual release

The sections below do the same things by hand on your own machine.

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

Run it with `POCKET_NAS_BIND` (default `0.0.0.0:8787`) and `POCKET_NAS_DATA_DIR`. The default data folder is `%APPDATA%\PocketNAS` on Windows and `~/Library/Application Support/PocketNAS` on macOS (a fresh install), and `data` next to the binary on Linux or when `data/hearth.db` already exists there (`--data-dir` does the same as the variable). Copy only the binary to another machine; it does not need `web/dist` at runtime.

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
