# Xcode Settings Checklist — Synapse Chat

> Pre-submission checklist for Xcode project settings, entitlements,
> Info.plist, privacy manifest, and versioning.

---

## 1. App Sandbox & Entitlements

### 1.1 `Synapse_Chat.entitlements`

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <!-- Push notifications (APNs) -->
    <key>com.apple.developer.aps-environment</key>
    <string>production</string>

    <!-- Keychain sharing across the app + extensions (if added later) -->
    <key>keychain-access-groups</key>
    <array>
        <string>$(AppIdentifierPrefix)zone.schaefer.synapse-chat</string>
    </array>

    <!-- App Sandbox (macOS) — restrict to network only -->
    <key>com.apple.security.app-sandbox</key>
    <true/>

    <key>com.apple.security.network.client</key>
    <true/>

    <key>com.apple.security.network.server</key>
    <false/>

    <!-- File access: user-selected only (for attachments) -->
    <key>com.apple.security.files.user-selected.read-write</key>
    <true/>

    <key>com.apple.security.files.bookmarks.app-scope</key>
    <true/>

    <!-- No camera, no microphone, no location, no contacts -->
    <key>com.apple.security.device.camera</key>
    <false/>
    <key>com.apple.security.device.microphone</key>
    <false/>
    <key>com.apple.security.personal-information.location</key>
    <false/>
    <key>com.apple.security.personal-information.addressbook</key>
    <false/>
    <key>com.apple.security.personal-information.photos-library</key>
    <false/>
</dict>
</plist>
```

### 1.2 iOS-specific entitlements

iOS does not use the full App Sandbox keys above; it relies on Info.plist
usage strings (see §3). The `aps-environment` and `keychain-access-groups`
entries apply to iOS as well.

### 1.3 tvOS-specific

- `aps-environment`: `production`
- No keychain sharing on tvOS (sandboxed per app).

---

## 2. Privacy Manifest — `PrivacyInfo.xcprivacy`

Place this file at `Synapse Chat/PrivacyInfo.xcprivacy` and add it to the
**Synapse Chat** target in Xcode (Project → Targets → Synapse Chat →
Build Phases → Copy Bundle Resources).

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <!-- We do NOT track users across apps or websites -->
    <key>NSPrivacyTracking</key>
    <false/>

    <!-- No tracking domains -->
    <key>NSPrivacyTrackingDomains</key>
    <array/>

    <!-- Data collected by the app -->
    <key>NSPrivacyCollectedDataTypes</key>
    <array>
        <dict>
            <key>NSPrivacyCollectedDataType</key>
            <string>NSPrivacyCollectedDataTypeEmailAddress</string>
            <key>NSPrivacyCollectedDataTypeLinked</key>
            <true/>
            <key>NSPrivacyCollectedDataTypeTracking</key>
            <false/>
            <key>NSPrivacyCollectedDataTypePurposes</key>
            <array>
                <string>NSPrivacyCollectedDataTypePurposeAppFunctionality</string>
            </array>
        </dict>
        <dict>
            <key>NSPrivacyCollectedDataType</key>
            <string>NSPrivacyCollectedDataTypeOtherUserContent</string>
            <key>NSPrivacyCollectedDataTypeLinked</key>
            <true/>
            <key>NSPrivacyCollectedDataTypeTracking</key>
            <false/>
            <key>NSPrivacyCollectedDataTypePurposes</key>
            <array>
                <string>NSPrivacyCollectedDataTypePurposeAppFunctionality</string>
            </array>
        </dict>
        <dict>
            <key>NSPrivacyCollectedDataType</key>
            <string>NSPrivacyCollectedDataTypeDeviceID</string>
            <key>NSPrivacyCollectedDataTypeLinked</key>
            <true/>
            <key>NSPrivacyCollectedDataTypeTracking</key>
            <false/>
            <key>NSPrivacyCollectedDataTypePurposes</key>
            <array>
                <string>NSPrivacyCollectedDataTypePurposeAppFunctionality</string>
            </array>
        </dict>
    </array>

    <!-- Required-reason APIs we use -->
    <key>NSPrivacyAccessedAPITypes</key>
    <array>
        <dict>
            <key>NSPrivacyAccessedAPIType</key>
            <string>NSPrivacyAccessedAPICategoryFileTimestamp</string>
            <key>NSPrivacyAccessedAPITypeReasons</key>
            <array>
                <!-- C617.1 — display file timestamps to the user -->
                <string>C617.1</string>
            </array>
        </dict>
        <dict>
            <key>NSPrivacyAccessedAPIType</key>
            <string>NSPrivacyAccessedAPICategoryUserDefaults</string>
            <key>NSPrivacyAccessedAPITypeReasons</key>
            <array>
                <!-- CA92.1 — store user preferences -->
                <string>CA92.1</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
```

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
</array>
```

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

<!-- Launch screen -->
<key>UILaunchScreen</key>
<dict>
    <key>UIColorName</key>
    <string>LaunchBackground</string>
</dict>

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
CURRENT_PROJECT_VERSION = 1;
```

Apply to **all targets** (iOS, macOS, tvOS) and **all configurations**
(Debug, Release).

### 4.2 Synchronise with `VERSION` file

The repo-level `VERSION` file must always match `MARKETING_VERSION`:

```
1.0.0
```

### 4.3 Bumping

| Release type | Action                                              |
|--------------|-----------------------------------------------------|
| Patch (1.0.0 → 1.0.1) | Bump `MARKETING_VERSION`, set `CURRENT_PROJECT_VERSION = 1` |
| Minor (1.0.0 → 1.1.0) | Bump `MARKETING_VERSION`, reset `CURRENT_PROJECT_VERSION = 1` |
| Major (1.0.0 → 2.0.0) | Bump `MARKETING_VERSION`, reset `CURRENT_PROJECT_VERSION = 1` |
| Same version, new upload | Keep `MARKETING_VERSION`, increment `CURRENT_PROJECT_VERSION` |

CI fails the build if these are out of sync with `VERSION`.

### 4.4 CI verification

Add to `.gitlab-ci.yml`:

```yaml
verify-version:
  stage: lint
  script:
    - REPO_VERSION=$(cat VERSION | tr -d '[:space:]')
    - PBX_VERSION=$(grep -A1 'MARKETING_VERSION' "Synapse Chat.xcodeproj/project.pbxproj" | head -1 | sed 's/.*= //;s/;//')
    - |
      if [ "$REPO_VERSION" != "$PBX_VERSION" ]; then
        echo "VERSION ($REPO_VERSION) != MARKETING_VERSION ($PBX_VERSION)"
        exit 1
      fi
```

---

## 5. Build Settings Checklist

| Setting                          | Value                                       |
|----------------------------------|---------------------------------------------|
| Swift Compiler Language Version  | Swift 5                                     |
| Swift Concurrency                | Strict Concurrency Checking = Minimal       |
| Deployment Target iOS            | 15.0                                        |
| Deployment Target macOS          | 15.0                                        |
| Deployment Target tvOS           | 17.0                                        |
| Bundle Identifier                | `zone.schaefer.synapse-chat`                |
| Code Signing Style               | Automatic                                   |
| Development Team                 | (your team ID)                              |
| Strip Swift Symbols              | Yes (Release)                               |
| Enable Bitcode                   | No (deprecated since Xcode 14)              |
| Asset Catalog Compiler           | Yes — AppIcon, AccentColor, Brand Assets    |
| Launch Screen                    | `LaunchBackground` color set                |

---

## 6. Capabilities Checklist (Xcode → Signing & Capabilities)

| Capability                | iOS | macOS | tvOS |
|---------------------------|-----|-------|------|
| Push Notifications        | ✅  | ❌    | ✅   |
| Background Modes          | ✅  | ❌    | ✅   |
| Keychain Sharing          | ✅  | ✅    | ❌   |
| App Sandbox               | n/a | ✅    | n/a |
| Hardened Runtime          | n/a | ✅    | n/a |
| iCloud (Documents)        | ❌  | ❌    | ❌   |
| Sign in with Apple        | ❌  | ❌    | ❌   |
| HealthKit                 | ❌  | ❌    | ❌   |
| HomeKit                   | ❌  | ❌    | ❌   |
| In-App Purchase           | ❌  | ❌    | ❌   |

For Background Modes, enable only:
- ✅ `remote-notification`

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
