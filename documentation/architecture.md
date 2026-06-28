# Architektur

## Übersicht

Synapse Chat ist als native SwiftUI-App für vier Apple-Plattformen
konzipiert (iOS, iPadOS, macOS, tvOS) und teilt sich zu über 95 % den
Code zwischen den Plattformen. Das zugrundeliegende Pattern ist MVVM
(Model–View–ViewModel) mit einer dünnen Service-Schicht für Netzwerk und
Persistenz. Diese Trennung erlaubt es, Views rein deklarativ in SwiftUI zu
schreiben, ohne Business-Logik in den View-Body zu mischen. Gleichzeitig
bleibt die Codebasis testbar, weil ViewModels als `@MainActor`-
ObservableObjects isoliert getestet werden können.

## Schichten

### View-Layer

Views sind reine SwiftUI-Komponenten und enthalten keine Business-Logik.
Sie beobachten ihre ViewModels über `@StateObject`, `@ObservedObject` oder
`@EnvironmentObject` und rendern ausschließlich abhängig vom State.
Beispiele: `LoginView.swift` (E-Mail/Passwort-Formular mit Link zur
Registrierung), `RegisterView.swift` (In-App-Registrierung mit
Passwort-Stärke-Indikator), `ChatView.swift` (Nachrichten-Liste mit
Pull-to-Refresh), `MessageBubbleView.swift` (einzelne Nachrichten-Blase),
`SettingsView.swift` (Theme-, Sprach-, Push-Toggles, Mind-Key-Verwaltung,
Links zu Mind-Management und Memory-Browser), `MemoryBrowserView.swift`
(Memory-Liste mit Suche und Verify-Toggle), `MindManagementView.swift`
(Mind anlegen, listen, löschen — Zyklus B Power-User-Feature),
`FilePreviewView.swift` (QuickLook auf iOS, NSWorkspace auf macOS) und
`StatusLEDView.swift` (Online-Status-Indikator).

### ViewModel-Layer

ViewModels sind mit `@MainActor` annotiert und implementieren
`ObservableObject`. Sie halten den UI-State (`@Published`-Properties) und
kapseln Use-Cases wie „Nachricht senden", „Memory durchsuchen" oder
„Push-Registrierung triggern". `ChatViewModel` ist das zentrale ViewModel
für die Chat-Szene: es orchestriert das adaptive Polling, hält die
Nachrichten-Liste und dispatched Send-/Reply-Aufrufe an `SynapseAPI`.
`SettingsViewModel` persistiert Theme-, Sprach- und Push-Einstellungen
über `UserDefaults` und `KeychainHelper`. `AuthManager` schließlich ist
das App-weite Singleton für Login-State und Session-Wiederherstellung.

### Service-Layer

Services kapseln Netzwerk- und Persistenz-Zugriff. Sie lassen sich in
zwei Gruppen einteilen:

- **`Sendable`-Services** (`final class … : Sendable`, alle Methoden
  `nonisolated`): `SynapseAPI` in `Network/SynapseAPI.swift` implementiert
  den gesamten REST-Client für das Synapse-Backend; `KeychainHelper` in
  `Network/KeychainHelper.swift` kapselt den sicheren Zugriff auf JWT
  und Mind Key im iOS-Keychain. Beide sind explizit `Sendable` und alle
  Instanz-Properties sind `nonisolated let`-gebunden, was unter
  Approachable Concurrency (`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`)
  erforderlich ist, damit `nonisolated`-Methoden aufrufbar bleiben.

- **`@MainActor`-Services** (`@MainActor final class`): `PushManager`,
  `FileDownloadManager` und `LoginRateLimiter` sind `@MainActor`-isolert,
  weil sie direkt an SwiftUI binden (`PushManager` ist `ObservableObject`
  und published `isRegistered`/`lastAPNsError`/`isSubscribed` State;
  `FileDownloadManager` published `isDownloadingFile`/`error` für die
  Chat-View; `LoginRateLimiter` wird synchron aus `AuthManager.login()`
  auf dem MainActor aufgerufen und published sperren-State). Diese Klassen
  sind bewusst nicht `Sendable`, weil ihre gesamte Verwendung ohnehin auf
  dem MainActor stattfindet und eine `Sendable`-Annotation nur künstlich
  Isolation-Hops erzwingen würde.

`PushManager` übernimmt die APNs-Token-Registrierung und Inline-Reply-
Verarbeitung. `FileDownloadManager` lädt Dateianhänge herunter und cached
sie lokal. `LoginRateLimiter` implementiert Client-seitigen Brute-Force-
Schutz mit exponentiellem Backoff. Die `Sendable`-Konvention gilt nur für
Netzwerk-/Persistenz-Services, die aus beliebigen Actor-Kontexten aufgerufen
werden müssen; reine UI-Verbund-Services bleiben `@MainActor`.

### Model-Layer

Modelle sind einfache `Codable`-Structs, die die JSON-Antworten des
Synapse-Servers abbilden. Beispiele: `UserInfo` (id, email, display_name),
`ChatMessage` (id, role, content, files, reply_to_id, created_at),
`ChatFile` (id, filename, mime_type, file_size), `ChatStatus` (status,
color, last_seen, seconds_ago), `MemoryEntry` (id, category, key, content,
source, confidence, verified_at, tags), `MemoryStats` (total, categories,
priorities, verified, unverified), `Mind` (id, name, mind_key, created_at)
und `AppSettings` (theme, language, pushEnabled). Die Modelle sind
 bewusst schlank und enthalten keine Logik; Validierung passiert im
ViewModel bzw. Service.

## Networking

`SynapseAPI` verwendet `URLSession` mit einer shared `URLSession`, die zur
Laufzeit durch eine gemockte ersetzt werden kann (`UITestMockURLProtocol`).
Alle Requests sind `async throws` und nutzen `HTTPURLResponse` für
Statuscode-Validierung. Fehler werden als `SynapseAPIError`-Enum geworfen,
das Fälle wie `.notAuthenticated`, `.invalidCredentials`, `.emailExists`,
`.unauthorized`, `.notFound`, `.rateLimited`, `.server`, `.network` und
`.mindKeyInvalid` unterscheidet. Die `LocalizedError`-Konformität liefert
für jeden Fall eine menschenlesbare Beschreibung, die direkt in der UI
angezeigt werden kann.

Die Basis-URL ist als `nonisolated static let productionBaseURL` in
`SynapseAPI.swift` hinterlegt und zeigt produktiv auf
`https://synapse.schaefer.zone`. Für Tests kann sie über
`defaultSession` ausgetauscht werden; der `UITestMockURLProtocol` fängt
Requests ab und liefert vordefinierte Responses, ohne echte Netzwerk-Aufrufe
zu tätigen. Die Authentifizierung läuft über einen JWT-Bearer-Token, der
in `KeychainHelper` unter dem Service `synapse-chat` und dem Account
`auth-token` gespeichert wird; der Mind Key für Memory-Endpunkte liegt
im selben Service unter dem Account `mind-key` (eigene `KeychainHelper`-
Instanz, siehe `SynapseAPI.mindKeychain`).

## Concurrency

Der Codebase nutzt Swift-5-Sprachmodus mit den **Approachable Concurrency**-
und **Default Actor Isolation = MainActor**-Optionen aus Xcode 16+ (Build-
Settings `SWIFT_APPROACHABLE_CONCURRENCY = YES`,
`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`). Diese Optionen aktivieren
Swift-6-typische Isolations-Semantiken (`@MainActor` als Default,
`nonisolated`-Methoden, `Sendable`-Konformität) bereits im Swift-5-Modus,
sodass die Codebasis inkrementell auf Swift 6 migriert werden kann,
ohne dass ein harter Umstieg erforderlich ist. Die `Sendable`-Services
(`SynapseAPI`, `KeychainHelper`) sind explizit als `Sendable` annotiert
und alle ihre Methoden als `nonisolated` deklariert; ihre Instanz-
Properties sind `nonisolated let`-gebunden, weil `let` unter default-
MainActor-Isolation sonst implizit MainActor-isoliert wäre, was
`nonisolated`-Methoden kaputt machen würde. Die `@MainActor`-Services
(`PushManager`, `FileDownloadManager`, `LoginRateLimiter`) sind bewusst
nicht `Sendable` (siehe Service-Layer oben), weil ihre gesamte
Verwendung ohnehin auf dem MainActor stattfindet. Die statische
`defaultSession`-Property in `SynapseAPI` ist `nonisolated(unsafe)`,
weil sie genau einmal beim App-Start gesetzt wird (in
`Synapse_ChatApp.init()`, wenn `-UITestMockMode` übergeben wird) –
bevor irgendeine `SynapseAPI`-Instanz existiert und bevor parallele
Zugriffe stattfinden können. `URLSession` selbst ist thread-safe für
Read-Zugriffe, daher ist `nonisolated(unsafe)` die korrekte und sichere
Annotation.

## Persistenz

Persistenz ist bewusst minimal gehalten: JWT und Mind Key im Keychain,
Theme/Sprache/Push-Toggles in `UserDefaults`, Datei-Cache unter
`FileManager.cachesDirectory`. Es gibt keine Core-Data- oder
SQLite-Datenbank in der App, weil die Single-Source-of-Truth der
Synapse-Server ist. Beim Logout werden alle lokalen Daten gelöscht
(Keychain-Einträge, Cache-Directory), sodass die App danach im
frischen Zustand ist. Die Session-Wiederherstellung beim App-Start
versucht, den JWT aus dem Keychain zu laden und gegen
`GET /chat/unread` zu validieren; schlägt das fehl (401), wird der
Login-Screen angezeigt.

## Multi-Plattform

Die Codebasis teilt sich zwischen iPhone, iPad, Mac und Apple TV über
SwiftUI-Conditional-Modifikatoren (`#if os(macOS)`, `#if os(tvOS)`) und
plattformspezifische View-Variants. Auf macOS wird `NSWorkspace` statt
`QuickLook` verwendet, auf tvOS entfällt der Datei-Download (nur Anzeige).
Der Apple-TV-Target ist der kleinste gemeinsame Nenner und unterstützt nur
Chat-Anzeige ohne Push (tvOS erlaubt keine APNs-Push-Notifications an
Dritt-Apps). Die plattformspezifischen Deployment-Targets sind in
`project.pbxproj` als `IPHONEOS_DEPLOYMENT_TARGET = 15.0`,
`MACOSX_DEPLOYMENT_TARGET = 15.0` und `TVOS_DEPLOYMENT_TARGET = 17.0`
hinterlegt; `SUPPORTED_PLATFORMS` führt `iphoneos`, `iphonesimulator`,
`macosx`, `appletvos` und `appletvsimulator`.


## State Management

Der UI-State wird konsequent über `@Published`-Properties in den ViewModels
gehalten, die von SwiftUI beim Verändern automatisch beobachtet werden. Das
`ChatViewModel` veröffentlicht beispielsweise die Nachrichten-Liste
(`@Published private(set) var messages: [ChatMessage] = []`), den
Eingabe-Text, den Online-Status und Loading-Indikatoren. Veränderungen
erfolgen ausschließlich auf dem `@MainActor`, weil SwiftUI Views nicht aus
Hintergrund-Threads mutiert werden dürfen. Netzwerk-Aufrufe starten in
`Task { }`-Blöcken, deren Resultate nach Abschluss via `await MainActor.run
{ ... }` oder implizit (weil das ViewModel ohnehin `@MainActor` ist) in die
`@Published`-Properties fließen.

Persistenter State (Login-Token, Mind Key, Theme, Sprache,
Push-Toggles) liegt nicht im ViewModel, sondern in `KeychainHelper` bzw.
`UserDefaults`. `AuthManager` lädt beim App-Start das JWT aus dem Keychain
und veröffentlicht über `@Published var isLoggedIn: Bool` den aktuellen
Login-Status, sodass `ContentView` automatisch zwischen Login-Screen und
Chat switcht. `SettingsViewModel` spiegelt `UserDefaults`-Werte in
`@Published`-Properties, damit Toggle-Änderungen sofort in der UI sichtbar
werden, und persistiert sie parallel über `UserDefaults.set`. Dieses Pattern
vermeidet Race-Conditions zwischen UI und Storage, weil stets die
`@Published`-Property als Single Source of Truth dient.

## Fehlerbehandlung

Netzwerkfehler werden im `SynapseAPI`-Service in das `SynapseAPIError`-Enum
übersetzt, das Differenzierung nach HTTP-Statuscode erlaubt: `.notAuthenticated`
(401 ohne Token), `.invalidCredentials` (401 bei Login), `.emailExists` (409
bei Registrierung), `.notFound` (404), `.rateLimited` (429 mit
`Retry-After`-Auswertung), `.server` (5xx) und `.network` (URLSession-Fehler
ohne HTTP-Response). Jeder Fall implementiert `LocalizedError` und liefert
eine menschenlesbare Beschreibung, die direkt in SwiftUI-Alerts angezeigt
werden kann. Im `ChatViewModel` werden Fehler in `@Published var errorMessage:
String?` geschrieben, was einen Alert triggert, der nach Bestätigung
zurückgesetzt wird.

Der `LoginRateLimiter` implementiert client-seitigen Brute-Force-Schutz mit
exponentiellem Backoff: nach drei fehlgeschlagenen Logins innerhalb von 60
Sekunden wird der Login-Button für 5 Sekunden gesperrt, bei jedem weiteren
Fehlversuch verdoppelt sich die Sperrzeit bis maximal 60 Sekunden. Dies
schützt den Server vor Password-Spraying und die User:in vor Account-Lockout
auf Serverseite. Die Sperrzeiten werden in `UserDefaults` persistiert, sodass
ein App-Neustart den Limiter nicht zurücksetzt. Für UI-Tests wird der Limiter
über das Launch-Argument `-UITestDisableRateLimiter` deaktiviert, damit
Mock-Logins sofort durchlaufen.

## Test-Strategie

Die Testsuite ist dreigeteilt: (1) Unit-Tests unter `Synapse ChatTests/`
testen ViewModels und Services isoliert, indem `SynapseAPI` über
`UITestMockURLProtocol` durch vordefinierte JSON-Fixtures ersetzt wird;
(2) UI-Tests unter `Synapse ChatUITests/` durchlaufen komplette Use-Cases wie
Login → Nachricht senden → Reply → Dateianhang → Logout und nutzen dasselbe
Mock-Protocol; (3) `LaunchTests` starten die App frisch und prüfen, dass der
Login-Screen korrekt erscheint. Coverage-Ziele liegen bei mindestens 80 %
für `Services/` und `ViewModels/`; UI-Test-Coverage fokussiert auf die
kritischen Flows. Neue Features sollen mit begleitenden Unit-Tests
ausgeliefert werden, Bugfixes mit mindestens einem Regression-Test, der den
Fehler vor dem Fix reproduziert. Die CI-Pipeline bricht ab, wenn Tests
fehl schlagen oder `xcodebuild` mit einem Exit-Code ungleich 0 zurückkehrt.
