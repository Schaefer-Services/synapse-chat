# Synapse Chat

> Native iOS / iPadOS / macOS / tvOS client for the [Synapse](https://synapse.schaefer.zone) AI server.

![Version](https://img.shields.io/badge/version-1.0.0-4f8cff)
![Platform](https://img.shields.io/badge/platform-iOS%2015+%20%7C%20macOS%2015+%20%7C%20tvOS%2017+-34d399)
![License](https://img.shields.io/badge/license-proprietary-orange)
![Languages](https://img.shields.io/badge/i18n-20%20languages-blue)

Synapse Chat is a SwiftUI-based multi-platform client for the self-hosted
Synapse AI server. It gives you a fast, native chat experience with your
personal AI assistant — adaptive polling for new messages, push notifications
with inline reply, file attachments, threaded replies, multi-device sync,
and 20-language localization.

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
- 💬 Adaptive polling for new messages (3s active / 10s idle / 30s background)
- 📎 File attachments (PDF, images, text, common documents up to 10 MB per file)
- ↩️ Reply / quote to specific messages (long-press)
- 🔔 Push notifications via APNs with inline reply from lock screen
- 🟢 Online presence and "last seen" timestamps
- 📜 Scrollable message history with pull-to-refresh
- 👁️ In-app file preview (QuickLook on iOS, default viewer on macOS)
- 🧠 Memory browser with search and human verification toggle

### Account & Settings
- 🔐 Secure login with bcrypt-hashed passwords
- 📝 In-app registration (email + password + optional display name)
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
┌─────────────────────────────────────────────────────────────┐
│                        SwiftUI Views                        │
│  (LoginView · ChatView · MessageBubble · SettingsView ·     │
│   MemoryBrowserView · FilePreviewView)                      │
└──────────────────────────────┬──────────────────────────────┘
                               │ observes
┌──────────────────────────────▼──────────────────────────────┐
│                     ViewModels (@MainActor)                 │
│        (AuthManager · ChatViewModel · SettingsViewModel)    │
└──────────────────────────────┬──────────────────────────────┘
                               │ uses
┌──────────────────────────────▼──────────────────────────────┐
│                    Services (Sendable / @MainActor)         │
│  SynapseAPI · PushManager · FileDownloadManager ·           │
│  KeychainHelper · LoginRateLimiter · DebouncedSearch        │
└──────────────────────────────┬──────────────────────────────┘
                               │ HTTPS
┌──────────────────────────────▼──────────────────────────────┐
│                     Synapse Server                          │
│            (https://synapse.schaefer.zone)                  │
└─────────────────────────────────────────────────────────────┘
```

### Layers

| Layer        | Responsibility                                                |
|--------------|---------------------------------------------------------------|
| **View**     | Pure SwiftUI views. No business logic.                        |
| **ViewModel**| `@MainActor` observable objects holding UI state.            |
| **Service**  | `Sendable` networking & persistence (URLSession + Keychain). |
| **Model**    | Plain `Codable` structs (`UserInfo`, `ChatMessage`, etc.).   |

### Key Files

| File                                       | Role                                            |
|--------------------------------------------|-------------------------------------------------|
| `Synapse_ChatApp.swift`                    | App entry point, scene wiring.                  |
| `ContentView.swift`                        | Root view router (logged-in vs. login).         |
| `SynapseAppDelegate.swift`                 | APNs token delivery via `UIApplicationDelegateAdaptor`. |
| `Network/SynapseAPI.swift`                 | REST client (login, chat, push, files, memory). |
| `Network/KeychainHelper.swift`             | Secure JWT + Mind Key storage.                  |
| `Managers/AuthManager.swift`               | Login state, session restore, token persistence.|
| `Managers/PushManager.swift`               | APNs registration, inline reply, push tap.      |
| `Managers/FileDownloadManager.swift`       | Attachment download + caching for preview.      |
| `Managers/LoginRateLimiter.swift`          | Client-side brute-force protection (exponential backoff). |
| `Helpers/DebouncedSearch.swift`            | Search input debouncing for Memory Browser.     |
| `ViewModels/ChatViewModel.swift`           | Message list, send, reply, adaptive polling.    |
| `ViewModels/SettingsViewModel.swift`       | Theme, language, push settings persistence.     |
| `Views/MemoryBrowserView.swift`            | Memory list, search, verify/unverify toggle.    |
| `Views/FilePreviewView.swift`              | QuickLook wrapper (iOS) / NSWorkspace open (macOS). |
| `Models/MemoryEntry.swift`                 | Memory model with confidence, tags, verification. |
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

If you run your own Synapse server, edit the `productionBaseURL` static
property in `Synapse Chat/Network/SynapseAPI.swift`:

```swift
nonisolated static let productionBaseURL: URL = URL(string: "https://your-server.example.com")
    ?? URL(fileURLWithPath: "/")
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
| `UIBackgroundModes`                | `remote-notification`, `fetch`     |
| `ITSAppUsesNonExemptEncryption`    | `false`                            |

> **App Transport Security (ATS):** No `NSAppTransportSecurity` key is
> present, so the iOS default ATS policy applies: HTTPS-only with TLS 1.2+
> minimum, no arbitrary HTTP loads allowed. This is the most secure
> configuration. The `productionBaseURL` uses `https://`.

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
via adaptive HTTP polling of `/chat/history?since=ID` (3s active, 10s idle,
30s background — see Bug E.5). All authenticated endpoints use a JWT Bearer
token stored in the Keychain.

### Authentication

```
POST /register                (no auth)
  Body: { "email": "...", "password": "...", "display_name": "..."? }
  → 200 { "status": "registered", "token": "<jwt>", "user": { "id", "email" } }
  → 409 if email already registered

POST /login                    (no auth)
  Body: { "email": "...", "password": "..." }
  → 200 { "status": "ok", "token": "<jwt>", "user": { "id", "email", "display_name" } }
  → 401 on invalid credentials

POST /logout                   (JWT)
  → 200 (best-effort; always clears local token)

GET  /chat/unread              (JWT) — token validity probe
  → 200 { "agent": N, "human": N }
```

### Chat

```
GET  /chat/history?limit=N     (JWT) — most recent N messages
GET  /chat/history?since=ID&limit=N  (JWT) — messages newer than ID
  → 200 { "messages": [...], "count": N }

POST /chat/send                (JWT)
  Body: { "content": "...", "reply_to_id": N? }
  → 200 { message object }

POST /chat/upload              (JWT, multipart/form-data)
  Fields: text, reply_to_id?, files[]
  → 200 { message object with files[] }

GET  /chat/status              (JWT) — agent online/idle/offline
  → 200 { "status", "color", "last_seen", "seconds_ago", "text" }

GET  /chat/unread              (JWT) — unread agent message count
  → 200 { "agent": N, "human": N }
```

### Files

```
GET  /chat/file/:id            (JWT) — download file bytes
  → 200 <binary data>

GET  /chat/files/:messageId    (JWT) — list files for a message
  → 200 { "files": [{ "id", "filename", "mime_type", "file_size" }] }
```

### Push

```
POST /push/subscribe           (JWT)
  Body: { "endpoint": "apns://<hex-token>", "keys": { "p256dh": "", "auth": "" } }
  → 200

POST /push/unsubscribe         (JWT)
  Body: { "endpoint": "apns://<hex-token>" }
  → 200
```

### Memory (requires Mind Key)

```
GET  /memory?key=<mindKey>&limit=N&offset=0   (JWT + Mind Key)
  → 200 { "memories": [...], "count": N }

GET  /memory/search?key=<mindKey>&q=...       (JWT + Mind Key)
  → 200 { "memories": [...] }

GET  /memory/stats             (JWT + Mind Key)
  → 200 { "total", "categories", "priorities", "verified", "unverified" }

POST /memory/:id/verify        (JWT only)
  → 200 { memory object with verified: true }

POST /memory/:id/unverify      (JWT only)
  → 200 { memory object with verified: false }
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

1. **lint** — Multi-language linters (markdown, yaml, json, xml, shell, python, js, css, html, toml, ini, env).
2. **test** — `xcodebuild test` on the latest available iPhone simulator.
3. **build** — Release archive for iOS, upload to TestFlight.
4. **publish** — App Store Connect upload (on tagged commits).

### Required CI secrets

| Variable                  | Purpose                            |
|---------------------------|------------------------------------|
| `APP_STORE_CONNECT_KEY`   | App Store Connect API key (JWT).   |
| `MATCH_PASSWORD`          | fastlane match cert repo password. |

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
│   ├── SynapseAppDelegate.swift       # APNs token delivery
│   ├── Info.plist
│   ├── Synapse_Chat.entitlements
│   ├── Helpers/
│   │   ├── PlatformColors.swift       # semantic colors + ThemeMode
│   │   ├── LanguageCatalog.swift      # 20-language catalog
│   │   └── DebouncedSearch.swift       # search debouncing helper
│   ├── Managers/
│   │   ├── AuthManager.swift          # login/session state
│   │   ├── PushManager.swift          # APNs + inline reply
│   │   ├── FileDownloadManager.swift  # attachment download/cache
│   │   └── LoginRateLimiter.swift     # brute-force protection
│   ├── Models/
│   │   ├── ChatMessage.swift
│   │   ├── ChatFile.swift
│   │   ├── ChatStatus.swift
│   │   ├── UserInfo.swift
│   │   ├── MemoryEntry.swift
│   │   ├── MemoryStats.swift
│   │   └── AppSettings.swift
│   ├── Network/
│   │   ├── SynapseAPI.swift           # REST client
│   │   ├── KeychainHelper.swift       # JWT + Mind Key storage
│   │   └── UITestMockURLProtocol.swift # UI test mock
│   ├── ViewModels/
│   │   ├── ChatViewModel.swift
│   │   └── SettingsViewModel.swift
│   ├── Views/
│   │   ├── LoginView.swift
│   │   ├── ChatView.swift
│   │   ├── MessageBubbleView.swift
│   │   ├── SettingsView.swift
│   │   ├── MemoryBrowserView.swift
│   │   ├── FilePreviewView.swift
│   │   └── StatusLEDView.swift
│   ├── Resources/
│   │   ├── en.lproj/Localizable.strings
│   │   ├── de.lproj/Localizable.strings
│   │   └── ... (20 languages)
│   └── Assets.xcassets/
├── Synapse ChatTests/                 # Unit tests (100+ tests)
├── Synapse ChatUITests/               # UI tests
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
