# Xcode Settings Checklist — Synapse Chat

> Pre-submission checklist for Xcode project settings, entitlements,
> Info.plist, privacy manifest, and versioning.

---

## 1. App Sandbox & Entitlements

### 1.1 `Synapse_Chat.entitlements`

The actual entitlements file at `Synapse Chat/Synapse_Chat.entitlements`
is intentionally minimal — only APNs is declared:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <!-- APNs environment. `development` is correct for TestFlight and
         debug builds. The CI promotion step rewrites this to `production`
         when archiving the App Store release build. -->
    <key>com.apple.developer.aps-environment</key>
    <string>development</string>
</dict>
</plist>
```

The `CODE_SIGN_ENTITLEMENTS = "Synapse Chat/Synapse_Chat.entitlements"`
build setting in `project.pbxproj` (Debug + Release) references this file.
Do NOT add entitlements the app does not actually use (keychain-access-
groups, app-sandbox, network.client, files.user-selected.read-write,
device.camera/microphone, …). Previously this checklist listed them as
"examples" — that was misleading because reviewers copied them verbatim
and ended up with a different entitlements file than what the project
actually ships. The macOS App Sandbox keys (`com.apple.security.app-sandbox`,
`com.apple.security.network.client`, …) are emitted by Xcode automatically
when `ENABLE_APP_SANDBOX = YES` is set in the build settings; they do not
need to be declared in the `.entitlements` file manually.

### 1.2 iOS-specific entitlements

iOS uses only the `com.apple.developer.aps-environment` entry above.
There is no `keychain-access-groups` entitlement because the app does not
share Keychain items with other apps/extensions.

### 1.3 tvOS-specific

- `aps-environment` is declared in the shared entitlements file but
  tvOS does not deliver APNs push tokens to third-party apps. The app
  compensates by relying on adaptive polling for new messages on tvOS
  (see `documentation/architecture.md` Multi-Plattform section).
- No keychain sharing on tvOS (sandboxed per app).

---

## 2. Privacy Manifest — `PrivacyInfo.xcprivacy`

The actual manifest at `Synapse Chat/PrivacyInfo.xcprivacy` declares
no tracking, no tracking domains, no collected data types (the iOS app
itself collects none — the Synapse server is the source of truth), and
three Required-Reason API categories: `UserDefaults` (CA92.1),
`FileTimestamp` (C617.1), and `DiskSpace` (E174.1). Because the project
uses a `PBXFileSystemSynchronizedRootGroup`, the file is automatically
included in the **Synapse Chat** target's Copy Bundle Resources — no
manual Xcode Build Phase wiring is needed.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>NSPrivacyTracking</key>
    <false/>
    <key>NSPrivacyTrackingDomains</key>
    <array/>
    <key>NSPrivacyCollectedDataTypes</key>
    <array/>
    <key>NSPrivacyAccessedAPITypes</key>
    <array>
        <dict>
            <key>NSPrivacyAccessedAPIType</key>
            <string>NSPrivacyAccessedAPICategoryUserDefaults</string>
            <key>NSPrivacyAccessedAPITypeReasons</key>
            <array>
                <string>CA92.1</string>
            </array>
        </dict>
        <dict>
            <key>NSPrivacyAccessedAPIType</key>
            <string>NSPrivacyAccessedAPICategoryFileTimestamp</string>
            <key>NSPrivacyAccessedAPITypeReasons</key>
            <array>
                <string>C617.1</string>
            </array>
        </dict>
        <dict>
            <key>NSPrivacyAccessedAPIType</key>
            <string>NSPrivacyAccessedAPICategoryDiskSpace</string>
            <key>NSPrivacyAccessedAPITypeReasons</key>
            <array>
                <string>E174.1</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
```

> Note: the App Store Connect Privacy Nutrition Label (§6 of
> `app-store-connect-setup.md`) is a *separate* declaration from this
> on-device manifest. The Nutrition Label may still list Email Address,
User Content (Chat), and Device ID (Push Token) because the *Synapse
> server* collects them; the on-device manifest only covers what the
> *iOS app binary itself* collects, which is none.

### Verification

After adding the file:

1. Build the app.
2. Archive it.
3. Run `xcrun privacy-manifest-validator Synapse\ Chat.app/PrivacyInfo.xcprivacy`.
4. Submit to App Store Connect — Apple will verify automatically during
   processing.

---

## 3. Info.plist Keys

### 3.1 Already in Info.plist

```xml
<key>UIBackgroundModes</key>
<array>
    <string>remote-notification</string>
    <string>fetch</string>
</array>
```

`remote-notification` lets APNs wake the app for inline-reply handling;
`fetch` is used by the adaptive-polling background task that fetches new
messages every 30 seconds while the app is in the background (see
`documentation/architecture.md` Networking section).

### 3.2 Add (if not present)

```xml
<!-- App Transport Security: enforce HTTPS -->
<key>NSAppTransportSecurity</key>
<dict>
    <key>NSAllowsArbitraryLoads</key>
    <false/>
    <key>NSExceptionDomains</key>
    <dict>
        <key>synapse.schaefer.zone</key>
        <dict>
            <key>NSIncludesSubdomains</key>
            <true/>
            <key>NSExceptionRequiresForwardSecrecy</key>
            <true/>
            <key>NSExceptionMinimumTLSVersion</key>
            <string>TLSv1.2</string>
        </dict>
    </dict>
</dict>

<!-- App declares no encryption that would require export compliance -->
<key>ITSAppUsesNonExemptEncryption</key>
<false/>

<!-- Localization: declare all 20 supported languages -->
<key>CFBundleLocalizations</key>
<array>
    <string>en</string>
    <string>de</string>
    <string>zh</string>
    <string>hi</string>
    <string>es</string>
    <string>fr</string>
    <string>ar</string>
    <string>pt</string>
    <string>ru</string>
    <string>ja</string>
    <string>it</string>
    <string>ko</string>
    <string>nl</string>
    <string>pl</string>
    <string>tr</string>
    <string>sv</string>
    <string>vi</string>
    <string>th</string>
    <string>id</string>
    <string>uk</string>
</array>

<!-- Development region (the language used if no .lproj matches) -->
<key>CFBundleDevelopmentRegion</key>
<string>en</string>

<!-- Launch screen: the project uses Xcode's auto-generated launch screen
     (INFOPLIST_KEY_UILaunchScreen_Generation = YES in project.pbxproj),
     so no UILaunchScreen dict is committed to Info.plist. If you later
     want a custom launch screen with a background colour, add a
     `LaunchBackground` entry to Assets.xcassets first, then add the
     UILaunchScreen dict below. -->

<!-- iPhone-only orientations: portrait + landscape (for chat on Plus/Pro Max) -->
<key>UISupportedInterfaceOrientations</key>
<array>
    <string>UIInterfaceOrientationPortrait</string>
    <string>UIInterfaceOrientationLandscapeLeft</string>
    <string>UIInterfaceOrientationLandscapeRight</string>
</array>

<!-- iPad: all orientations -->
<key>UISupportedInterfaceOrientations~ipad</key>
<array>
    <string>UIInterfaceOrientationPortrait</string>
    <string>UIInterfaceOrientationPortraitUpsideDown</string>
    <string>UIInterfaceOrientationLandscapeLeft</string>
    <string>UIInterfaceOrientationLandscapeRight</string>
</array>

<!-- tvOS: landscape only (added via target-specific Info.plist overrides) -->
```

### 3.3 Usage description strings

> ⚠️ Synapse Chat does NOT actually request any of the sensitive permissions
> below. We list them here so the checkboxes are explicit:

| Key                                              | Set to | Reason                              |
|--------------------------------------------------|--------|-------------------------------------|
| `NSCameraUsageDescription`                       | ❌     | App does not use camera.            |
| `NSMicrophoneUsageDescription`                   | ❌     | App does not use microphone.        |
| `NSPhotoLibraryUsageDescription`                 | ❌     | App does not access photo library.  |
| `NSPhotoLibraryAddUsageDescription`              | ❌     | App does not save to photo library. |
| `NSLocationWhenInUseUsageDescription`            | ❌     | App does not request location.      |
| `NSLocationAlwaysUsageDescription`               | ❌     | App does not request location.      |
| `NSContactsUsageDescription`                     | ❌     | App does not access contacts.       |
| `NSCalendarsUsageDescription`                    | ❌     | App does not access calendars.      |
| `NSRemindersUsageDescription`                    | ❌     | App does not access reminders.      |
| `NSHealthShareUsageDescription`                  | ❌     | App does not read HealthKit.        |
| `NSHealthUpdateUsageDescription`                 | ❌     | App does not write HealthKit.       |
| `NSHomeKitUsageDescription`                      | ❌     | App does not use HomeKit.           |
| `NSMotionUsageDescription`                       | ❌     | App does not use motion sensors.    |
| `NSSiriUsageDescription`                         | ❌     | App does not use SiriKit.           |
| `NSSpeechRecognitionUsageDescription`            | ❌     | App does not use speech recognition.|
| `NSUserTrackingUsageDescription`                 | ❌     | App does not track.                 |
| `NSFaceIDUsageDescription`                       | ❌     | App does not use Face ID.           |
| `NSBluetoothAlwaysUsageDescription`              | ❌     | App does not use Bluetooth.         |
| `NSLocalNetworkUsageDescription`                 | ❌     | App does not use local network.     |
| `NSAppleMusicUsageDescription`                   | ❌     | App does not access media library.  |

If you later add any of these, the string must be **human-readable** and
explain precisely why the data is needed — Apple rejects generic text.

---

## 4. Versioning

### 4.1 In `project.pbxproj`

```pbx
MARKETING_VERSION = 1.0.0;
CURRENT_PROJECT_VERSION = 6;
```

`MARKETING_VERSION` is the user-visible version (must match the `VERSION`
file in the repo root). `CURRENT_PROJECT_VERSION` is the build number; the
committed value is `6` (a stable base that does not conflict with the CI
offset, see §4.3). The committed value is only used for local `xcodebuild`
runs; the CI `build:ios` job rewrites it before every archive (see
`.gitlab-ci.yml`). Apply both to **all targets** (app, tests, UI tests) and
**all configurations** (Debug, Release).

### 4.2 Synchronise with `VERSION` file

The repo-level `VERSION` file must always match `MARKETING_VERSION`:

```
1.0.0
```

### 4.3 Bumping

| Release type | Action                                              |
|--------------|-----------------------------------------------------|
| Patch (1.0.0 → 1.0.1) | Bump `MARKETING_VERSION` + `VERSION` file; do NOT touch `CURRENT_PROJECT_VERSION` (CI manages it) |
| Minor (1.0.0 → 1.1.0) | Bump `MARKETING_VERSION` + `VERSION` file; do NOT touch `CURRENT_PROJECT_VERSION` |
| Major (1.0.0 → 2.0.0) | Bump `MARKETING_VERSION` + `VERSION` file; do NOT touch `CURRENT_PROJECT_VERSION` |
| Same version, new upload | Keep `MARKETING_VERSION`; CI increments `CURRENT_PROJECT_VERSION` automatically |

The CI `build:ios` job derives `CURRENT_PROJECT_VERSION` from the Git
commit count + offset 100 (see `.gitlab-ci.yml`):

```bash
COMMIT_COUNT=$(git rev-list --count HEAD 2>/dev/null || echo "0")
BUILD_NUMBER=$((COMMIT_COUNT + 100))
sed -i '' -E "s/CURRENT_PROJECT_VERSION = [0-9]+;/CURRENT_PROJECT_VERSION = ${BUILD_NUMBER};/g" \
  "Synapse Chat.xcodeproj/project.pbxproj"
```

This guarantees every CI build has a unique, monotonically increasing
number that App Store Connect will accept. The committed base value of
`6` is reserved for local manual builds and does not conflict with the
CI offset (manual offset 6 vs. CI offset 100).

### 4.4 CI verification

A version-sync lint job is recommended but not yet present in
`.gitlab-ci.yml`. Until it lands, verify locally before each release:

```bash
REPO_VERSION=$(cat VERSION | tr -d '[:space:]')
PBX_VERSION=$(grep -m1 'MARKETING_VERSION' "Synapse Chat.xcodeproj/project.pbxproj" | sed 's/.*= //;s/;//')
if [ "$REPO_VERSION" != "$PBX_VERSION" ]; then
  echo "VERSION ($REPO_VERSION) != MARKETING_VERSION ($PBX_VERSION)"
  exit 1
fi
```

This check is part of the Pre-Release-Checkliste in
`documentation/deployment.md`. A future MR will fold it into the `lint`
stage of `.gitlab-ci.yml`.

---

## 5. Build Settings Checklist

These are the actual values committed in `project.pbxproj` for the
**Synapse Chat** app target (Debug + Release):

| Setting                          | Value                                       |
|----------------------------------|---------------------------------------------|
| Swift Compiler Language Version  | Swift 5 (`SWIFT_VERSION = 5.0`)             |
| Swift Concurrency                | Approachable Concurrency (`SWIFT_APPROACHABLE_CONCURRENCY = YES`, `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`) |
| Deployment Target iOS            | 15.0 (`IPHONEOS_DEPLOYMENT_TARGET`)         |
| Deployment Target macOS          | 15.0 (`MACOSX_DEPLOYMENT_TARGET`)           |
| Deployment Target tvOS           | 17.0 (`TVOS_DEPLOYMENT_TARGET`)             |
| Supported Platforms              | `iphoneos iphonesimulator macosx appletvos appletvsimulator` |
| Bundle Identifier                | `de.schaefer-services.Synapse-Chat`         |
| Code Signing Style               | Automatic                                   |
| Code Signing Entitlements        | `Synapse Chat/Synapse_Chat.entitlements`    |
| Development Team                 | `SL5RL7BA4C`                                |
| App Sandbox                      | Enabled (`ENABLE_APP_SANDBOX = YES`)        |
| Hardened Runtime                 | Enabled (`ENABLE_HARDENED_RUNTIME = YES`)   |
| Enable Bitcode                   | No (deprecated since Xcode 14)              |
| Asset Catalog Compiler           | AppIcon + AccentColor + all appicon assets  |
| Launch Screen                    | Auto-generated (`INFOPLIST_KEY_UILaunchScreen_Generation = YES`) — no `LaunchBackground` color set exists |
| String Catalog                   | Generate symbols (`STRING_CATALOG_GENERATE_SYMBOLS = YES`) |

> Note: Swift's "Strict Concurrency Checking" setting is intentionally
> *not* used. The project compiles in Swift-5 language mode with the
> Xcode-16 "Approachable Concurrency" option, which enables Swift-6-
> style default-MainActor isolation incrementally. See
> `documentation/architecture.md` Concurrency section for the rationale.

---

## 6. Capabilities Checklist (Xcode → Signing & Capabilities)

| Capability                | iOS | macOS | tvOS |
|---------------------------|-----|-------|------|
| Push Notifications        | ✅  | ❌    | ❌   |
| Background Modes          | ✅  | ❌    | ❌   |
| Keychain Sharing          | ❌  | ❌    | ❌   |
| App Sandbox               | n/a | ✅    | n/a |
| Hardened Runtime          | n/a | ✅    | n/a |
| iCloud (Documents)        | ❌  | ❌    | ❌   |
| Sign in with Apple        | ❌  | ❌    | ❌   |
| HealthKit                 | ❌  | ❌    | ❌   |
| HomeKit                   | ❌  | ❌    | ❌   |
| In-App Purchase           | ❌  | ❌    | ❌   |

> tvOS push is marked ❌ because tvOS does not deliver APNs push tokens
> to third-party apps. The Apple TV target relies on adaptive polling
> for new messages instead (see `documentation/architecture.md`
> Multi-Plattform section). macOS push is also ❌ because the macOS
> target does not register for APNs in `PushManager` (the entitlements
> file declares `aps-environment` for the whole app, but macOS users do
> not receive push notifications — push is iOS/iPadOS only in the
> current implementation). Keychain Sharing is ❌ across all platforms
> because the app does not share Keychain items with other apps or
> extensions.

For Background Modes, the Info.plist declares:
- ✅ `remote-notification`
- ✅ `fetch`

---

## 7. Final Pre-Archive Checklist

Run through this list every time before archiving:

- [ ] All targets signed with the correct Team + Provisioning Profile.
- [ ] `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` bumped correctly.
- [ ] `VERSION` file matches `MARKETING_VERSION`.
- [ ] `PrivacyInfo.xcprivacy` is in the target's Copy Bundle Resources.
- [ ] No usage-description keys present that the app doesn't actually use.
- [ ] App Transport Security disallows arbitrary loads.
- [ ] `ITSAppUsesNonExemptEncryption` = `false`.
- [ ] Launch screen configured.
- [ ] App icon set contains all required sizes (no missing icon warning).
- [ ] No `print()` statements in production code (use `os_log` instead).
- [ ] Scheme → Archive → Build Configuration = Release.
- [ ] Archive → Validate → Upload to App Store Connect.
- [ ] Verify in ASC that the build shows "Processed" within ~10 min.
