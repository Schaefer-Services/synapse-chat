# Synapse Chat

> Native iOS / iPadOS / macOS / tvOS client for the [Synapse](https://synapse.schaefer.zone) AI server.

![Version](https://img.shields.io/badge/version-1.0.0-4f8cff)
![Platform](https://img.shields.io/badge/platform-iOS%2015+%20%7C%20macOS%2015+%20%7C%20tvOS%2017+-34d399)
![License](https://img.shields.io/badge/license-proprietary-orange)
![Languages](https://img.shields.io/badge/i18n-20%20languages-blue)

Synapse Chat is a SwiftUI-based multi-platform client for the self-hosted
Synapse AI server. It gives you a fast, native chat experience with your
personal AI assistant — real-time message streaming, push notifications,
file attachments, replies, multi-device sync, and 20-language localization.

---

## Table of Contents

1. [Overview](#overview)
2. [Features](#features)
3. [Requirements](#requirements)
4. [Architecture](#architecture)
5. [Getting Started](#getting-started)
6. [Building](#building)
7. [Configuration](#configuration)
8. [API](#api)
9. [Internationalization](#internationalization)
10. [Testing](#testing)
11. [CI/CD](#cicd)
12. [Deployment](#deployment)
13. [Project Structure](#project-structure)
14. [License & Contact](#license--contact)

---

## Overview

Synapse Chat is the official Apple-platform client for [Synapse](https://synapse.schaefer.zone),
a self-hostable AI assistant server. The app connects to a Synapse instance over
HTTPS, authenticates with email + password, and renders conversations with a
modern, native UI.

Key properties:

- **Self-hosted by design** — your conversations never leave your server.
- **Push notifications** — receive instant alerts when your AI replies.
- **Multi-device** — iPhone, iPad, Mac and Apple TV from a single codebase.
- **Dark / Light / Automatic** appearance.
- **20 languages** out of the box.

---

## Features

### Chat
- 💬 Real-time streaming responses (token-by-token)
- 📎 File attachments (PDF, images, text, common documents up to 10 MB per file)
- ↩️ Reply / quote to specific messages
- 🔔 Push notifications via APNs
- 🟢 Online presence and "last seen" timestamps
- 📜 Infinite scroll message history
- 👁️ In-app file preview (QuickLook on iOS, default viewer on macOS)

### Account & Settings
- 🔐 Secure login with bcrypt-hashed passwords
- 🌗 Theme: Automatic / Light / Dark
- 🌍 Language: 20 built-in localizations
- 🔔 Per-device push notification toggles
- 📤 One-tap logout (clears local cache)

### Platform
- 📱 iPhone (iOS 15+)
- 📱 iPad (iPadOS 15+)
- 💻 Mac (macOS 15+ — Apple Silicon & Intel)
- 📺 Apple TV (tvOS 17+)

---

## Requirements

| Component         | Minimum Version         |
|-------------------|-------------------------|
| iOS / iPadOS      | 15.0                    |
| macOS             | 15.0 (Sequoia)          |
| tvOS              | 17.0                    |
| Xcode             | 16.0                    |
| Swift             | 5.9                     |
| Synapse Server    | 1.0+                    |

> The Apple TV target currently requires Xcode 16 and the tvOS 17 SDK.

---

## Architecture

Synapse Chat follows the **MVVM (Model–View–ViewModel)** pattern with a thin
service layer for networking and persistence.

```
┌─────────────────────────────────────────────────────────┐
│                        SwiftUI Views                     │
│  (LoginView · ChatView · MessageBubble · SettingsView)   │
└──────────────────────────────┬──────────────────────────┘
                               │ observes
┌──────────────────────────────▼──────────────────────────┐
│                     ViewModels (@MainActor)              │
│        (AuthViewModel · ChatViewModel · SettingsVM)      │
└──────────────────────────────┬──────────────────────────┘
                               │ uses
┌──────────────────────────────▼──────────────────────────┐
│                    Services (actors)                      │
│  APIClient · PushService · PollingClient · KeychainStore   │
└──────────────────────────────┬──────────────────────────┘
                               │ HTTPS
┌──────────────────────────────▼──────────────────────────┐
│                     Synapse Server                        │
│            (https://synapse.schaefer.zone)                │
└───────────────────────────────────────────────────────────┘
```

### Layers

| Layer        | Responsibility                                                |
|--------------|---------------------------------------------------------------|
| **View**     | Pure SwiftUI views. No business logic.                        |
| **ViewModel**| `@MainActor` observable objects holding UI state.            |
| **Service**  | `actor`-isolated networking & persistence (SwiftData / URLSess). |
| **Model**    | Plain `Codable` structs and SwiftData `@Model` classes.       |

### Key Files

| File                                       | Role                                            |
|--------------------------------------------|-------------------------------------------------|
| `Synapse_ChatApp.swift`                    | App entry point, scene wiring.                  |
| `ContentView.swift`                        | Root view router (logged-in vs. login).         |
| `Network/SynapseAPI.swift`                 | REST client (login, chat, push, files, memory). |
| `Network/KeychainHelper.swift`             | Secure token + Mind Key storage.                |
| `Managers/AuthManager.swift`               | Login state, session restore, token persistence.|
| `Managers/PushManager.swift`               | APNs registration, inline reply, push tap.      |
| `Managers/FileDownloadManager.swift`       | Attachment download + caching for preview.      |
| `ViewModels/ChatViewModel.swift`           | Message list, send, reply, 3-second polling.    |
| `ViewModels/SettingsViewModel.swift`        | Theme, language, push settings persistence.     |
| `Resources/{lang}.lproj/Localizable.strings`| UI strings per language.                       |

---

## Getting Started

### Prerequisites

1. macOS 14+ with Xcode 16+.
2. An Apple Developer account (free works for personal device testing;
   paid account required for TestFlight & App Store).
3. Access to a running Synapse server (default: `https://synapse.schaefer.zone`).
4. CocoaPods / SPM dependencies are vendored — no extra setup needed.

### Clone

```bash
git clone https://gitlab.com/schaefer-services/synapse-chat.git
cd synapse-chat
open "Synapse Chat.xcodeproj"
```

---

## Building

### 1. Open in Xcode

```bash
open "Synapse Chat.xcodeproj"
```

### 2. Configure signing

1. Select the **Synapse Chat** target.
2. **Signing & Capabilities** tab.
3. Choose your **Team**.
4. Set the **Bundle Identifier** (e.g. `zone.schaefer.synapse-chat`).
5. Enable **Automatically manage signing**.

### 3. Configure server URL (optional)

If you run your own Synapse server, edit `Config.swift`:

```swift
enum Config {
    static let serverURL = URL(string: "https://synapse.schaefer.zone")!
}
```

### 4. Build & Run

- Pick a simulator (iPhone 15 Pro recommended).
- Press <kbd>⌘R</kbd> to build and run.

### 5. Build for device

- Plug in your iPhone / iPad.
- Select it in the device dropdown.
- Press <kbd>⌘R</kbd>.
- Trust your developer certificate on the device under
  *Settings → General → VPN & Device Management*.

### Command-line build

```bash
xcodebuild \
  -project "Synapse Chat.xcodeproj" \
  -scheme "Synapse Chat" \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath build/SynapseChat.xcarchive \
  archive
```

---

## Configuration

### Info.plist

| Key                                | Value                              |
|------------------------------------|------------------------------------|
| `UIBackgroundModes`                | `remote-notification`              |
| `NSAppTransportSecurity`           | enforces HTTPS                     |
| `CFBundleLocalizations`            | 20 language codes (auto from .lproj)|
| `ITSAppUsesNonExemptEncryption`    | `false`                            |

### Entitlements (`Synapse_Chat.entitlements`)

```xml
<key>com.apple.developer.aps-environment</key>
<string>development</string> <!-- or production -->
<key>keychain-access-groups</key>
<array>
    <string>$(AppIdentifierPrefix)zone.schaefer.synapse-chat</string>
</array>
```

### Privacy Manifest (`PrivacyInfo.xcprivacy`)

A privacy manifest is included declaring:

- **NSPrivacyTracking** = `false`
- **NSPrivacyTrackingDomains** = `[]`
- **NSPrivacyCollectedDataTypes** = email, name (optional), user content (messages)
- **NSPrivacyAccessedAPITypes** = `NSPrivacyAccessedAPICategoryFileTimestamp`

See `documentation/aso/xcode-settings-checklist.md` for the full template.

---

## API

Synapse Chat consumes the Synapse REST API. Multi-device sync is achieved
via 3-second polling of `/chat/history?since=ID`. Endpoints used:

### Authentication

```
POST /api/auth/login
  Body: { "email": "...", "password": "..." }
  → 200 { "token": "...", "user": { "id": "...", "email": "..." } }
  → 401 on failure
```

### Chat

```
GET  /api/chats                         → list conversations
GET  /api/chats/{id}/messages?before={ts}&limit=50
POST /api/chats/{id}/messages
  Body: { "text": "...", "replyTo": "...", "attachmentId": "..." }
WS   /api/chats/{id}/stream             → token-streamed AI responses
```

### Files

```
POST /api/files        (multipart)     → { "id": "...", "url": "..." }
GET  /api/files/{id}                   → file bytes
```

### Push

```
POST /api/push/register
  Body: { "token": "...", "platform": "ios", "bundleId": "..." }
DELETE /api/push/register/{token}
```

### Presence

```
GET /api/users/{id}/presence
  → { "online": true, "lastSeen": "2025-06-25T14:23:01Z" }
```

Full OpenAPI spec: <https://synapse.schaefer.zone/api/docs>

---

## Internationalization

Synapse Chat ships with **20 languages** out of the box:

| Code | Language     | Code | Language     |
|------|--------------|------|--------------|
| en   | English      | ja   | 日本語        |
| de   | Deutsch      | it   | Italiano     |
| zh   | 简体中文      | ko   | 한국어        |
| hi   | हिन्दी        | nl   | Nederlands   |
| es   | Español      | pl   | Polski       |
| fr   | Français     | tr   | Türkçe       |
| ar   | العربية      | sv   | Svenska      |
| pt   | Português    | vi   | Tiếng Việt   |
| ru   | Русский      | th   | ไทย          |
|      |              | id   | Bahasa Indonesia |
|      |              | uk   | Українська   |

All UI strings live in `Synapse Chat/Resources/{lang}.lproj/Localizable.strings`
and are accessed in code via `String(localized:)` or `LocalizedStringKey`:

```swift
Text("login.title")                // SwiftUI auto-localizes
Text(String(localized: "chat.send"))
```

### Adding a new language

1. Create `Resources/{code}.lproj/Localizable.strings`.
2. Translate all keys (use `en.lproj` as the template).
3. Add the language code to the project's `CFBundleLocalizations` in Xcode:
   *Project → Info → Localizations → +*.
4. Run `xcodebuild` to verify.

---

## Testing

The project includes two test targets:

| Target                          | Purpose                              |
|---------------------------------|--------------------------------------|
| `Synapse ChatTests`             | Unit tests (ViewModels, Services).   |
| `Synapse ChatUITests`           | UI tests (LaunchTests + flow tests). |

### Run tests

```bash
xcodebuild test \
  -project "Synapse Chat.xcodeproj" \
  -scheme "Synapse Chat" \
  -destination 'platform=iOS Simulator,name=iPhone 15 Pro'
```

### Coverage

Aim for ≥ 80 % on `Services/` and `ViewModels/`. UI test coverage focuses on
the critical flows: login, send message, reply, attach file, settings toggle.

---

## CI/CD

We use **GitLab CI** with a macOS runner (see `.gitlab-ci.yml`).

### Pipeline stages

1. **lint** — SwiftLint + custom rules.
2. **test** — `xcodebuild test` on iPhone 15 Pro simulator.
3. **build** — Release archive for iOS, macOS, tvOS.
4. **screenshot** — fastlane snapshot for ASO assets.
5. **beta** — upload to TestFlight (only on `main`).
6. **release** — upload to App Store Connect (only on tagged commits).

### Required CI secrets

| Variable                  | Purpose                            |
|---------------------------|------------------------------------|
| `APP_STORE_CONNECT_KEY`   | App Store Connect API key (JWT).   |
| `MATCH_PASSWORD`          | fastlane match cert repo password. |
| `SLACK_WEBHOOK`           | Build status notifications.        |

---

## Deployment

### TestFlight (Beta)

1. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.pbxproj`.
2. Commit + push to `main` (CI triggers beta upload).
3. Add test notes in App Store Connect → TestFlight.
4. Distribute to internal + external testers.

### App Store (Production)

1. Update `documentation/aso/metadata.txt` if needed.
2. Generate fresh screenshots via `documentation/aso/screenshot-automation.sh`.
3. Tag the commit: `git tag v1.0.0 && git push --tags`.
4. CI builds + uploads to App Store Connect.
5. Submit for review in ASC.
6. After approval, release immediately or schedule phased rollout.

### Pre-release checklist

- [ ] All tests green on CI.
- [ ] `MARKETING_VERSION` matches `VERSION` file.
- [ ] Privacy policy URL reachable: <https://synapse.schaefer.zone/privacy>.
- [ ] Screenshots updated for all device sizes.
- [ ] Release notes ready (de, en at minimum).
- [ ] Privacy manifest reviewed.

---

## Project Structure

```
synapse-chat/
├── Synapse Chat/
│   ├── Synapse_ChatApp.swift          # @main entry
│   ├── ContentView.swift              # root view
│   ├── Info.plist
│   ├── Synapse_Chat.entitlements
│   ├── Resources/
│   │   ├── en.lproj/Localizable.strings
│   │   ├── de.lproj/Localizable.strings
│   │   └── ... (20 languages)
│   └── Assets.xcassets/
├── Synapse ChatTests/                 # Unit tests
├── Synapse ChatUITests/               # UI tests
├── web/                               # Landing + privacy + support pages
│   ├── index.html
│   ├── privacy.html
│   ├── privacy_appletv.html
│   ├── support.html
│   ├── .htaccess
│   └── synapse-logo.svg
├── documentation/
│   ├── user-guide.md
│   └── aso/
│       ├── app-store-connect-setup.md
│       ├── metadata.txt
│       ├── description.html
│       ├── screenshot-concept.md
│       ├── screenshot-automation.sh
│       ├── xcode-settings-checklist.md
│       ├── review-guidelines-checklist.md
│       └── troubleshooting-guide.md
├── README.md                          # this file
└── VERSION                            # 1.0.0
```

---

## License & Contact

**Proprietary** — © 2025 Schäfer Services. All rights reserved.

Source code available at <https://gitlab.com/schaefer-services/synapse-chat>.

- **Web**: <https://synapse.schaefer.zone>
- **Support**: <synapse@schaefer.zone>
- **Issues**: <https://gitlab.com/schaefer-services/synapse-chat/-/issues>
