# Synapse Chat

> Native iOS-, iPadOS-, macOS- und tvOS-Client für den
> [Synapse](https://synapse.schaefer.zone)-KI-Server.

![Version](https://img.shields.io/badge/version-1.0.0-4f8cff)
![Plattform](https://img.shields.io/badge/plattform-iOS%2015+%20%7C%20macOS%2015+%20%7C%20tvOS%2017+-34d399)
![Lizenz](https://img.shields.io/badge/lizenz-propriet%C3%A4r-orange)
![Sprachen](https://img.shields.io/badge/i18n-20%20Sprachen-blue)

Synapse Chat ist ein in SwiftUI geschriebener Multi-Plattform-Client für den
selbstgehosteten Synapse-KI-Server. Die App bietet eine schnelle, native
Chat-Erfahrung mit dem persönlichen KI-Assistenten und unterstützt adaptives
Polling für neue Nachrichten, Push-Benachrichtigungen mit Inline-Antwort,
Dateianhänge, Thread-Antworten, Multi-Device-Sync und Lokalisierung in 20
Sprachen. Sie ist bewusst schlank gehalten und folgt dem MVVM-Pattern mit
einer dünnen Service-Schicht für Netzwerk und Persistenz.

## Übersicht

Synapse Chat ist der offizielle Apple-Plattform-Client für
[Synapse](https://synapse.schaefer.zone), einen selbsthostbaren
KI-Assistenten-Server. Die App verbindet sich über HTTPS mit einer
Synapse-Instanz, authentifiziert sich per E-Mail und Passwort und
rendert Konversationen mit einer modernen nativen UI. Alle Daten bleiben auf
dem eigenen Server, die App selbst speichert nur die für den Login und die
Push-Benachrichtigungen notwendigen Token im Keychain. Die Codebasis ist für
iPhone, iPad, Mac und Apple TV aus einem Guss und teilt sich zu über 95 %
den SwiftUI-Code zwischen den Plattformen.

Eigenschaften im Überblick:

- **Self-Hosted by Design** – Konversationen verlassen niemals den eigenen
  Server, alle Requests laufen über HTTPS gegen die selbstgewählte
  Synapse-Instanz.
- **Push-Benachrichtigungen** – sofortige Alerts via APNs, inklusive
  Inline-Antwort direkt vom Sperrbildschirm.
- **Multi-Device** – iPhone, iPad, Mac und Apple TV aus einer Codebasis.
- **Dark/Light/Automatic** – Appearance folgt dem System oder wird
  erzwungen.
- **20 Sprachen** – Out-of-the-Box-Lokalisierung für die wichtigsten
  Märkte.

## Features

### Chat

- 💬 Adaptives Polling für neue Nachrichten (3 Sek aktiv, 10 Sek idle,
  30 Sek im Hintergrund).
- 📎 Dateianhänge (PDF, Bilder, Text, gängige Dokumente bis 10 MB pro
  Datei).
- ↩️ Antworten/Zitate auf konkrete Nachrichten per Long-Press.
- 🔔 Push-Benachrichtigungen via APNs mit Inline-Reply vom
  Sperrbildschirm (iOS, iPadOS, macOS – tvOS unterstützt keine APNs-
  Push-Notifications an Dritt-Apps, siehe `documentation/architecture.md`
  Abschnitt Multi-Plattform).
- 🟢 Online-Präsenz und „Zuletzt gesehen"-Zeitstempel.
- 📜 Scrollbare Nachrichten-Historie mit Pull-to-Refresh.
- 👁️ In-App-Dateivorschau (QuickLook auf iOS, Standard-Viewer auf macOS).
- 🧠 Memory-Browser mit Suche und Mensch-Verifikation.

### Konto & Einstellungen

- 🔐 Sicheres Login mit bcrypt-gehashten Passwörtern.
- 📝 In-App-Registrierung (E-Mail + Passwort + optionaler Anzeigename).
- 🌗 Theme: Automatic / Light / Dark.
- 🌍 Sprache: 20 eingebaute Lokalisierungen.
- 🔔 Per-Device-Push-Benachrichtigungs-Toggles.
- 📤 One-Tap-Logout (löscht lokalen Cache inkl. Keychain).

### Plattform

- 📱 iPhone (iOS 15+)
- 📱 iPad (iPadOS 15+)
- 💻 Mac (macOS 15+ – Apple Silicon und Intel)
- 📺 Apple TV (tvOS 17+)

## Voraussetzungen

| Komponente       | Mindestversion                |
|------------------|-------------------------------|
| iOS / iPadOS     | 15.0                          |
| macOS            | 15.0 (Sequoia)                |
| tvOS             | 17.0                          |
| Xcode            | 16.0                          |
| Swift            | 5.9                           |
| Synapse Server   | 1.0+                          |

Die Apple-TV-Target benötigt aktuell Xcode 16 und das tvOS 17 SDK. Für
TestFlight- und App-Store-Uploads ist ein kostenpflichtiger Apple-Developer-
Account erforderlich; ein kostenloser Account reicht für lokale Gerätetests.

## Architektur

Synapse Chat folgt dem **MVVM (Model–View–ViewModel)**-Pattern mit einer
dünnen Service-Schicht für Netzwerk und Persistenz. Views sind reine
SwiftUI-Komponenten ohne Business-Logik, ViewModels sind `@MainActor`-
Observable-Objekte, die UI-State halten, und Services sind entweder
`Sendable`-Klassen (für Netzwerk und Keychain-Zugriff) oder
`@MainActor`-Klassen (für UI-verbundene Services wie `PushManager`,
`FileDownloadManager`, `LoginRateLimiter`). Modelle sind einfache
`Codable`-Structs.

```text
┌─────────────────────────────────────────────────────────────┐
│                        SwiftUI Views                        │
│  LoginView · RegisterView · ChatView · MessageBubble ·     │
│   SettingsView · MemoryBrowserView · MindManagementView ·    │
│   FilePreviewView · StatusLEDView                            │
└──────────────────────┬──────────────────────────────────────┘
                       │ beobachtet
┌──────────────────────▼──────────────────────────────────────┐
│                  ViewModels (@MainActor)                     │
│       AuthManager · ChatViewModel · SettingsViewModel        │
└──────────────────────┬──────────────────────────────────────┘
                       │ verwendet
┌──────────────────────▼──────────────────────────────────────┐
│             Services (Sendable / @MainActor)                 │
│  SynapseAPI · PushManager · FileDownloadManager ·            │
│  KeychainHelper · LoginRateLimiter                           │
└──────────────────────┬──────────────────────────────────────┘
                       │ HTTPS
┌──────────────────────▼──────────────────────────────────────┐
│                     Synapse Server                           │
│             (https://synapse.schaefer.zone)                  │
└─────────────────────────────────────────────────────────────┘
```

`Sendable`-Services (`SynapseAPI`, `KeychainHelper`) sind explizit
`Sendable` mit `nonisolated`-Methoden und können aus jedem Actor-Kontext
aufgerufen werden. `@MainActor`-Services (`PushManager`,
`FileDownloadManager`, `LoginRateLimiter`) sind an den MainActor
gebunden, weil sie direkt an SwiftUI-Views binden. View-Helfer wie
`DebouncedSearch`, `LanguageManager`, `ActiveMindStore` und
`PlatformColors` liegen in `Helpers/` und sind keine Services im
obigen Sinn.

| Schicht    | Verantwortung                                                |
|------------|--------------------------------------------------------------|
| **View**   | Pure SwiftUI-Views, keine Business-Logik.                   |
| **ViewModel** | `@MainActor`-Observable-Objekte für UI-State.            |
| **Service** | `Sendable` (Netzwerk/Persistenz) oder `@MainActor` (UI-Verbund).|
| **Model**  | Plain `Codable`-Structs (`UserInfo`, `ChatMessage` etc.).   |

Wichtige Dateien sind `Synapse_ChatApp.swift` (App-Entry-Point,
Scene-Wiring), `ContentView.swift` (Root-View-Router), `SynapseAppDelegate
.swift` (APNs-Token via `UIApplicationDelegateAdaptor`), `Network/SynapseAPI
.swift` (REST-Client für Login, Chat, Push, Files, Memory), `Network/
KeychainHelper.swift` (sichere JWT- und Mind-Key-Speicherung),
`Managers/AuthManager.swift` (Login-State, Session-Wiederherstellung),
`Managers/PushManager.swift` (APNs-Registrierung, Inline-Reply),
`Managers/FileDownloadManager.swift` (Attachment-Download & Cache) und
`Managers/LoginRateLimiter.swift` (Client-seitiger Brute-Force-Schutz mit
exponentiellem Backoff).

## Installation

### Voraussetzungen

1. macOS 14+ mit Xcode 16+.
2. Apple-Developer-Account (kostenlos für Gerätetests, kostenpflichtig für
   TestFlight & App Store).
3. Zugriff auf einen laufenden Synapse-Server (Default:
   `https://synapse.schaefer.zone`).
4. CocoaPods/SPM-Dependencies sind vendored – kein extra Setup nötig.

### Klonen & Öffnen

```bash
git clone https://gitlab.com/schaefer-services/synapse-chat.git
cd synapse-chat
open "Synapse Chat.xcodeproj"
```

### Signing konfigurieren

1. Target **Synapse Chat** auswählen.
2. Tab **Signing & Capabilities** öffnen.
3. **Team** auswählen.
4. **Bundle Identifier** übernehmen — der projektseitig vorgegebene
   Wert ist `de.schaefer-services.Synapse-Chat` und muss für
   App-Store-Uploads exakt so bleiben (App Store Connect lehnt
   abweichende Bundle-IDs mit derselben App-ID ab).
5. **Automatically manage signing** aktivieren.

### Server-URL konfigurieren (optional)

Falls ein eigener Synapse-Server läuft, wird die statische Property
`productionBaseURL` in `Synapse Chat/Network/SynapseAPI.swift` angepasst:

```swift
nonisolated static let productionBaseURL: URL = URL(string: "https://your-server.example.com")
    ?? URL(fileURLWithPath: "/")
```

### Bauen & Ausführen

- Simulator auswählen (iPhone 15 Pro empfohlen).
- <kbd>⌘R</kbd> zum Bauen und Ausführen.

### Bauen für Gerät

- iPhone/iPad per USB anschließen.
- Gerät im Device-Dropdown auswählen.
- <kbd>⌘R</kbd> drücken.
- Developer-Zertifikat auf dem Gerät unter
  *Einstellungen → Allgemein → VPN & Geräte-Management* vertrauen.

### Kommandozeilen-Build

```bash
xcodebuild \
  -project "Synapse Chat.xcodeproj" \
  -scheme "Synapse Chat" \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath build/SynapseChat.xcarchive \
  archive
```

## API

Synapse Chat nutzt die Synapse-REST-API. Multi-Device-Sync läuft über
adaptives HTTP-Polling gegen `/chat/history?since=ID` (3 Sek aktiv, 10 Sek
idle, 30 Sek im Hintergrund). Alle authentifizierten Endpunkte erwarten
einen JWT-Bearer-Token, der im Keychain gespeichert ist.

### Authentifizierung

```text
POST /register                (kein Auth)
  Body: { "email": "...", "password": "...", "display_name": "..."? }
  → 200 { "status": "registered", "token": "<jwt>", "user": { "id", "email" } }
  → 409 wenn E-Mail bereits registriert

POST /login                    (kein Auth)
  Body: { "email": "...", "password": "..." }
  → 200 { "status": "ok", "token": "<jwt>", "user": { "id", "email", "display_name" } }
  → 401 bei falschen Credentials

POST /logout                   (JWT)
  → 200 (Best-Effort; löscht immer den lokalen Token)

GET  /chat/unread              (JWT) — Token-Validitäts-Check
  → 200 { "agent": N, "human": N }
```

### Chat

```text
GET  /chat/history?limit=N     (JWT) — die N neuesten Nachrichten
GET  /chat/history?since=ID&limit=N  (JWT) — Nachrichten neuer als ID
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

### Dateien, Push & Memory

```text
GET  /chat/file/:id            (JWT) — Datei-Bytes herunterladen
GET  /chat/files/:messageId    (JWT) — Dateien zu einer Nachricht listen
POST /push/subscribe           (JWT)
POST /push/unsubscribe         (JWT)
GET  /memory?key=<mindKey>     (JWT + Mind Key)
GET  /memory/search?key=<mindKey>&q=... (JWT + Mind Key)
GET  /memory/stats             (JWT + Mind Key)
POST /memory/:id/verify        (nur JWT)
POST /memory/:id/unverify      (nur JWT)
```

Die vollständige OpenAPI-Spezifikation liegt unter
<https://synapse.schaefer.zone/api/docs>.

## Internationalisierung

Synapse Chat liefert **20 Sprachen** out-of-the-box: Englisch, Deutsch,
Chinesisch (vereinfacht), Hindi, Spanisch, Französisch, Arabisch,
Portugiesisch, Russisch, Japanisch, Italienisch, Koreanisch, Niederländisch,
Polnisch, Türkisch, Schwedisch, Vietnamesisch, Thai, Indonesisch und
Ukrainisch. Alle UI-Strings liegen in
`Synapse Chat/Resources/{lang}.lproj/Localizable.strings` und werden im Code
via `String(localized:)` oder `LocalizedStringKey` referenziert.

### Neue Sprache hinzufügen

1. `Resources/{code}.lproj/Localizable.strings` anlegen.
2. Alle Keys übersetzen (Vorlage: `en.lproj`).
3. Sprachcode in Xcode unter *Project → Info → Localizations → +* aufnehmen.
4. `xcodebuild` ausführen und verifizieren.

## CI/CD

Die Pipeline nutzt **GitLab CI** mit einem macOS-Runner (Tags: `macos-arm`)
und inkludiert die Templates `schaeferms/ci-templates/templates/lint.yml`
und `templates/ios-xcode.yml`. Die Stages sind `lint`, `test`, `build` und
`publish`. Der `lint`-Stage prüft 13 Dateitypen (Markdown, YAML, JSON, XML,
Shell, Python, JS, CSS, HTML, TOML, INI, ENV). Im `test`-Stage läuft
`xcodebuild test` auf dem neuesten verfügbaren iPhone-Simulator, dessen Name
dynamisch via `xcrun simctl list devices available` ermittelt wird – das
macht die Pipeline robust gegen Xcode-Versionswechsel (iPhone 16/17/18).

Der `build:ios`-Job inkrementiert `CURRENT_PROJECT_VERSION` automatisch aus
der Git-Commit-Count (plus Offset 100), weil App Store Connect Uploads mit
bereits verwendeter Build-Nummer ablehnt. Das Signing läuft über
`fastlane match` gegen das `apple-certificates`-Repo, der finale Upload zu
TestFlight über `fastlane pilot`. Wenn der Upload fehlschlägt, bricht der
Job mit einer detaillierten Fehlermeldung und Handlungsanleitung ab (Commit
`cbc2a8b9` in `ci-templates`). Benötigte CI-Variablen sind
`APP_STORE_CONNECT_KEY` (App Store Connect API-Key als JWT) und
`MATCH_PASSWORD` (Passwort für das fastlane-match-Cert-Repo).

## Deployment

### TestFlight (Beta)

1. `MARKETING_VERSION` in `project.pbxproj` (alle Targets, Debug + Release)
   und in der `VERSION`-Datei auf denselben Wert setzen. Die CI
   inkrementiert `CURRENT_PROJECT_VERSION` automatisch aus dem Git-Commit-
   Count + Offset 100, sodass kein manueller Eingriff nötig ist.
2. Commit + Push nach `main` (CI triggert Beta-Upload).
3. Testnotizen in App Store Connect → TestFlight hinterlegen.
4. An interne und externe Tester verteilen.

### App Store (Produktion)

1. `documentation/aso/metadata.txt` bei Bedarf aktualisieren.
2. Frische Screenshots via `documentation/aso/screenshot-automation.sh`
   generieren.
3. Commit taggen: `git tag v1.0.0 && git push --tags`.
4. CI baut + lädt zu App Store Connect hoch.
5. In ASC einreichen und Review abwarten.
6. Nach Approval sofort veröffentlichen oder Phased Rollout planen.

### Pre-Release-Checkliste

- [ ] Alle Tests grün auf CI.
- [ ] `MARKETING_VERSION` stimmt mit `VERSION`-Datei überein.
- [ ] Privacy-Policy-URL erreichbar: <https://synapse.schaefer.zone/privacy>.
- [ ] Screenshots für alle Device-Größen aktualisiert.
- [ ] Release-Notes fertig (mindestens de, en).
- [ ] Privacy-Manifest geprüft.

## Projektstruktur

```text
synapse-chat/
├── Synapse Chat/
│   ├── Synapse_ChatApp.swift          # @main-Entry
│   ├── ContentView.swift              # Root-View
│   ├── SynapseAppDelegate.swift       # APNs-Token-Delivery
│   ├── Info.plist
│   ├── Synapse_Chat.entitlements      # APNs-Environment (referenziert via CODE_SIGN_ENTITLEMENTS)
│   ├── PrivacyInfo.xcprivacy         # Apple Privacy Manifest (Required-Reason APIs)
│   ├── Helpers/                       # PlatformColors, LanguageCatalog, LanguageManager, ActiveMindStore, DebouncedSearch
│   ├── Managers/                      # AuthManager, PushManager, FileDownloadManager, LoginRateLimiter
│   ├── Models/                        # ChatMessage, ChatFile, UserInfo, MemoryEntry, Mind, …
│   ├── Network/                       # SynapseAPI, KeychainHelper, UITestMockURLProtocol
│   ├── ViewModels/                    # ChatViewModel, SettingsViewModel
│   ├── Views/                         # LoginView, RegisterView, ChatView, MessageBubbleView, MemoryBrowserView, MindManagementView, FilePreviewView, StatusLEDView, SettingsView
│   ├── Resources/                     # 20 .lproj/Localizable.strings
│   └── Assets.xcassets/
├── Synapse ChatTests/                 # Unit-Tests
├── Synapse ChatUITests/               # UI-Tests
├── documentation/
│   ├── user-guide.md
│   ├── architecture.md
│   ├── deployment.md
│   ├── development.md
│   └── aso/                           # App Store Optimization (nicht anfassen)
├── README.md                          # diese Datei
└── VERSION                            # 1.0.0
```



## Dokumentation

Die weiterführende Dokumentation liegt im Verzeichnis `documentation/` und
richtet sich an unterschiedliche Leser:innen: `architecture.md` dokumentiert
die MVVM-Schichten, das Service-Layer-Design und die Swift-6-Strict-Concurrency-
Konventionen; `deployment.md` behandelt TestFlight, App-Store-Release,
Code-Signing über `fastlane match` sowie die Pre-Release-Checkliste;
`development.md` erklärt das Setup, die Testsuite, die Code-Struktur und den
Merge-Request-Workflow; `user-guide.md` ist der Endanwender-Leitfaden auf
Englisch mit Schritt-für-Schritt-Anleitungen zu Chat, Dateianhängen, Reply,
Push und Multi-Device. Die App-Store-Optimization-Dateien unter
`documentation/aso/` (Metadaten, Screenshots, Review-Guidelines) sind
operativ und werden von der CI gepflegt.

| Datei | Inhalt |
|---|---|
| `documentation/architecture.md` | MVVM-Schichten, Service-Layer, Swift 6 Concurrency |
| `documentation/deployment.md` | TestFlight, App Store, Code-Signing, Pre-Release |
| `documentation/development.md` | Setup, Tests, Code-Struktur, UI-Tests, MR-Workflow |
| `documentation/user-guide.md` | Endanwender-Leitfaden (EN) |
| `documentation/aso/` | App Store Optimization (operativ, nicht anfassen) |

## Lizenz & Kontakt

**Proprietär** – © 2025 Schäfer Services. Alle Rechte vorbehalten.

Quellcode unter <https://gitlab.com/schaefer-services/synapse-chat>.

- **Web**: <https://synapse.schaefer.zone>
- **Support**: <synapse@schaefer.zone>
- **Issues**: <https://gitlab.com/schaefer-services/synapse-chat/-/issues>
