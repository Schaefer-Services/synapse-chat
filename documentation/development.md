# Entwicklung

## Setup

Nach dem Klonen des Repositories
(`git clone https://gitlab.com/schaefer-services/synapse-chat.git`) wird
das Projekt in Xcode 16+ geöffnet: `open "Synapse Chat.xcodeproj"`. Es
sind keine externen Dependencies zu installieren, weil CocoaPods/SPM nicht
verwendet werden und alle Hilfsklassen direkt im Quelltext liegen. Für
gerätespezifische Tests muss ein Apple-Developer-Zertifikat im Keychain
hinterlegt sein; für Simulator-Tests reicht ein kostenloser
Apple-Developer-Account. Die App verbindet sich per Default mit
`https://synapse.schaefer.zone`; für lokale Server-Tests kann die
`productionBaseURL` in `Synapse Chat/Network/SynapseAPI.swift` angepasst
werden.

## Tests

Die Testsuite besteht aus zwei Targets: `Synapse ChatTests` (Unit-Tests
für ViewModels und Services) und `Synapse ChatUITests` (UI-Tests für
kritische Flows wie Login, Nachricht senden, Reply, Dateianhang,
Settings-Toggle). Die Tests können über `xcodebuild test` oder direkt
in Xcode (⌘U) ausgeführt werden. Das empfohlene Test-Ziel ist der
iPhone-Simulator, weil die UI-Tests für Touch-Interaktionen ausgelegt
sind; Mac- und tvOS-Tests laufen nur eingeschränkt.

```bash
xcodebuild test \
  -project "Synapse Chat.xcodeproj" \
  -scheme "Synapse Chat" \
  -destination 'platform=iOS Simulator,name=iPhone 15 Pro'
```

Die Coverage-Ziele liegen bei mindestens 80 % für `Services/` und
`ViewModels/`; UI-Test-Coverage fokussiert auf die kritischen Flows
Login, Nachricht senden, Reply, Dateianhang und Settings-Toggle. Neue
Features sollen mit begleitenden Unit-Tests ausgeliefert werden, Bugfixes
mit mindestens einem Regression-Test, der den Fehler vor dem Fix
reproduziert. Die CI-Pipeline bricht ab, wenn Tests fehlschlagen oder
`xcodebuild` mit einem Exit-Code ungleich 0 zurückkehrt.

## Code-Struktur

Die Quelltexte sind nach Verantwortlichkeiten organisiert:

- `Synapse Chat/Synapse_ChatApp.swift` – `@main`-Entry, Scene-Wiring
- `Synapse Chat/ContentView.swift` – Root-View-Router (eingeloggt vs. Login)
- `Synapse Chat/SynapseAppDelegate.swift` – APNs-Token-Delivery via
  `UIApplicationDelegateAdaptor`
- `Synapse Chat/Helpers/` – PlatformColors (semantische Farben + ThemeMode),
  LanguageCatalog (20-Sprachen-Katalog), LanguageManager (Runtime-Swizzle
  für per-App-Sprachwechsel), ActiveMindStore (Persistenz des aktiven Mind
  in UserDefaults), DebouncedSearch (Search-Debouncing)
- `Synapse Chat/Managers/` – AuthManager, PushManager, FileDownloadManager,
  LoginRateLimiter
- `Synapse Chat/Models/` – Codable-Structs für alle API-Antworten
- `Synapse Chat/Network/` – SynapseAPI (REST-Client), KeychainHelper,
  UITestMockURLProtocol
- `Synapse Chat/ViewModels/` – ChatViewModel, SettingsViewModel
- `Synapse Chat/Views/` – Alle SwiftUI-Views (LoginView, RegisterView,
  ChatView, MessageBubbleView, SettingsView, MemoryBrowserView,
  MindManagementView, FilePreviewView, StatusLEDView)
- `Synapse Chat/Resources/{lang}.lproj/Localizable.strings` – 20 Sprachen
- `Synapse ChatTests/` – Unit-Tests
- `Synapse ChatUITests/` – UI-Tests

## Swift Concurrency (Approachable Concurrency)

Synapse Chat wird im Swift-5-Sprachmodus gebaut, nutzt aber die in Xcode 16+
eingeführten **Approachable Concurrency**-Optionen, die Swift-6-typische
Isolations-Semantiken inkrementell aktivieren. Wichtige Konventionen:

- **`Sendable`-Services** (`SynapseAPI`, `KeychainHelper`) sind `Sendable`
  und alle Methoden `nonisolated`. Ihre Instanz-Properties sind
  `nonisolated let`-gebunden (explizit erforderlich unter
  `-default-isolation=MainActor`).
- **`@MainActor`-Services** (`PushManager`, `FileDownloadManager`,
  `LoginRateLimiter`) sind `@MainActor final class` und bewusst *nicht*
  `Sendable`, weil sie direkt an SwiftUI binden. Neue Services, die
  `@Published`-State halten oder synchron aus Views aufgerufen werden,
  gehören in diese Kategorie.
- Statische Overrides wie `defaultSession` sind `nonisolated(unsafe)`,
  weil sie genau einmal beim App-Start gesetzt werden.
- ViewModels sind `@MainActor`-annotiert und halten `@Published`-State.
- Netzwerk-Aufrufe aus ViewModels heraus erfolgen über `Task { }`-Blöcke,
  die im `@MainActor`-Kontext laufen und nach Abschluss die
  `@Published`-Properties aktualisieren.

Bei neuen Services ist diese Konvention konsequent weiterzuführen, weil
andernfalls der `NonisolatedNonsendingByDefault`-Check anspringt und
Build-Fehler produziert. Insbesondere das Hinzufügen von `var`-Properties
zu `Sendable`-Klassen ist verboten; stattdessen sollten neue Services
immutable initialisiert werden und State in `@MainActor`-ViewModels
gehalten werden. Reine UI-Verbund-Services (die nicht aus Hintergrund-
Kontexten aufgerufen werden müssen) sollten als `@MainActor final class`
ohne `Sendable` deklariert werden.

## UI-Tests

UI-Tests nutzen `UITestMockURLProtocol`, um Netzwerk-Aufrufe abzufangen und
vordefinierte Responses zurückzuliefern. Das Mock-Protocol wird in
`Synapse_ChatApp.init()` aktiviert, wenn der Launch-Argument
`-UITestMockMode` übergeben wird, und ersetzt die `defaultSession` in
`SynapseAPI`. So können UI-Tests deterministisch laufen, ohne von einem
echten Synapse-Server abzuhängen. Neue UI-Tests sollten das Mock-Protocol
nutzen und die zu erwartenden JSON-Responses als Fixtures im Test-Target
ablegen. Die `LaunchTests`-Variante startet die App frisch und prüft, dass
der Login-Screen korrekt erscheint; die `FlowTests`-Variante durchläuft
komplette Use-Cases wie Login → Nachricht senden → Reply → Logout.

## Merge-Request-Workflow

Der Default-Branch `main` ist geschützt; direkte Pushes sind nicht erlaubt.
Beiträge werden als Merge Request aus einem Feature-Branch gestellt, der
regulär von `main` abzweigt. Die Pipeline muss vor dem Merge grün sein,
und zwar sowohl für den Feature-Branch als auch für den Merge-Result in
`main` (dafür triggert `.gitlab-ci.yml` den `test:ios`-Job auch auf
`merge_request_event`). Reviewer achten besonders auf die
Approachable-Concurrency-Konventionen
(`Sendable`-Konformität, `nonisolated`-Annotationen), Security-relevante
Änderungen an `KeychainHelper` oder `AuthManager` und neue externe
Dependencies (die idealerweise vermieden werden). Nach dem Merge läuft die
Pipeline automatisch auf `main` und lädt im Erfolgsfall direkt zu
TestFlight hoch.

## Debugging

Für das lokale Debugging reicht es, die App in Xcode auszuführen (⌘R) und
die Konsole zu beobachten; `SynapseAPI` schreibt bei Fehlern
detaillierte Logs via `print()` und `os_log`. Für das Debuggen von
Push-Benachrichtigungen hilft das Setzen der
`Synapse_Chat.entitlements`-APS-Environment auf `development` und die
Verwendung eines Development-APNs-Zertifikats. Bei Signierungsproblemen
sollte zunächst `fastlane match development` ausgeführt werden, um das
lokale Zertifikat aufzufrischen. Für UI-Tests mit echten Netzwerk-Aufrufen
kann der `-UITestMockMode`-Launch-Argument weggelassen werden, was die
App gegen den produktiven Synapse-Server testen lässt – das ist aber nur
für manuelle Smoke-Tests gedacht und nicht für CI-Läufe.

## Code-Style

Swift-Code folgt den offiziellen Swift-API-Design-Guidelines: Typen und
Protokolle in PascalCase, Methoden und Properties in camelCase,
Konstanten in camelCase (nicht UPPER_SNAKE_CASE). Views werden als
`Struct`-Konforme `View`-Implementierungen geschrieben, ViewModels als
`@MainActor final class`. `Combine` wird ausschließlich für `@Published`
verwendet und muss bei Bedarf explizit importiert werden (Swift 6
re-exportiert es nicht mehr transitiv via SwiftUI). Dateinamen folgen dem
Schema `<Rolle><Name>.swift` (z. B. `LoginView.swift`,
`ChatViewModel.swift`, `SynapseAPI.swift`), was die Navigation in Xcode
erleichtert. Imports werden alphabetisch sortiert und aufgeteilt in
erst Framework-Imports (Foundation, SwiftUI, Combine) und danach
projektinterne Imports.

SwiftUI-Views sollen rein deklarativ sein und keine Business-Logik
enthalten; Calculationen gehören ins ViewModel, View-Helper wie
`PlatformColors` und `DebouncedSearch` dürfen verwendet werden, weil sie
rein präsentativ sind. Naming folgt den Apple-Swift-Konventionen: Typen in
`PascalCase`, Properties und Methoden in `camelCase`, Konstanten in
`camelCase` (nicht `UPPER_SNAKE_CASE`, weil Swift das nicht idiomatisch
ist). Dateinamen in `Synapse Chat/Views/` enden immer auf `View`
(`LoginView.swift`, `ChatView.swift`), in `Synapse Chat/ViewModels/` auf
`ViewModel`, in `Synapse Chat/Models/` auf nichts Spezielles. Imports sollen
explizit sein (`import SwiftUI`, `import Foundation`) und nicht über
`@_implementationOnly` laufen, weil das nur für Bibliotheken relevant ist.

Kommentare werden sparsam eingesetzt: vor allem für komplexe
Business-Logik, Workarounds und TODO-Markierungen (`// TODO(name): ...`),
die in einem späteren MR adressiert werden. Offensichtlicher Code wird
nicht kommentiert. Doc-Kommentare (`/// ...`) sind für öffentliche
Methoden und Properties in `SynapseAPI`, `KeychainHelper` und den ViewModels
erwartet, weil Xcode sie in der Quick-Help anzeigt. Für Localizable.strings
gilt: Jeder Key soll sprechend sein (z. B. `chat.send.button.title`) und in
der englischen Vorlage (`en.lproj/Localizable.strings`) als erstes
angelegt werden, bevor andere Sprachen folgen. Übersetzungen in neuen
Sprachen müssen vollständig sein, sonst fällt die App in der betroffenen
Sprache auf Englisch zurück, was in der CI-Lint-Stage zwar nicht scheitert,
aber im Review auffallen sollte.


### Erweiterte Debugging-Techniken

Für die Fehlersuche hat sich folgende Vorgehensweise bewährt: (1) im
`ChatViewModel` einen Breakpoint auf die `errorMessage`-Property setzen, um
unerwartete Fehler-States direkt zu sehen; (2) in `SynapseAPI` die
`printRequest`-Option aktivieren, die jeden Request-URL und -Body auf der
Konsole ausgibt – das geht über eine `#if DEBUG`-Bedingung, die nur in
Debug-Builds aktiv ist; (3) für Netzwerkfehler den `UITestMockURLProtocol`
mit `defaultSession` überschreiben und gezielt fehlerhafte Responses
zurückliefern, um Error-Handling-Pfade zu testen; (4) Push-Benachrichtigungen
mit dem Befehl `xcrun simctl push booted de.schaefer-services.Synapse-Chat
payload.json` lokal testen, ohne auf einen echten APNs-Server angewiesen zu
sein.

SwiftUI-Layout-Probleme lassen sich über `XCargs` in Xcode aktivieren:
`-com.apple.CoreData.ConcurrencyDebug 1` zeigt Threading-Fehler in
CoreData-Stacks an, `CA_DEBUG=response_logging 1` protokolliert
CoreAnimation-Rendering-Pfade. Für Memory-Leak-Suche empfiehlt sich das
Instruments-Tool „Leaks" mit dem Template „SwiftUI Leaks", das nach jedem
View-Wechsel auf unerwartete Retain-Zyklen prüft. Bei Concurrency-Warnungen
sollte die erste Aktion immer sein, den betroffenen Service auf `Sendable`
zu setzen und `nonisolated` zu annotieren; wenn das nicht reicht, ist
häufig der eigentliche Fehler im ViewModel, das eine `@Published`-Property
aus einem Hintergrund-Thread mutieren will – Lösung:
`await MainActor.run { ... }` um die Mutation wickeln.
