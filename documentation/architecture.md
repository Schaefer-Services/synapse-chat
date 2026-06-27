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
Beispiele: `LoginView.swift` (E-Mail/Passwort-Formular),
`ChatView.swift` (Nachrichten-Liste mit Pull-to-Refresh),
`MessageBubbleView.swift` (einzelne Nachrichten-Blase),
`SettingsView.swift` (Theme- und Push-Toggles),
`MemoryBrowserView.swift` (Memory-Liste mit Suche und Verify-Toggle),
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

Services sind `Sendable`-Klassen, die Netzwerk- und Persistenz-Zugriff
kapseln. Die wichtigste Klasse ist `SynapseAPI` in
`Network/SynapseAPI.swift`, die den gesamten REST-Client für das
Synapse-Backend implementiert. Sie ist `Sendable` und alle Methoden sind
`nonisolated`, sodass sie aus beliebigen Actor-Kontexten aufgerufen werden
können. Alle Instanz-Properties sind `nonisolated let`-gebunden, was unter
Swift 6 strict-concurrency explizit erforderlich ist.
`KeychainHelper` kapselt den sicheren Zugriff auf JWT und Mind Key im
iOS-Keychain und ist ebenfalls `Sendable`. `PushManager` übernimmt die
APNs-Token-Registrierung und Inline-Reply-Verarbeitung.
`FileDownloadManager` lädt Dateianhänge herunter und cached sie lokal.
`LoginRateLimiter` implementiert Client-seitigen Brute-Force-Schutz mit
exponentiellem Backoff.

### Model-Layer

Modelle sind einfache `Codable`-Structs, die die JSON-Antworten des
Synapse-Servers abbilden. Beispiele: `UserInfo` (id, email, display_name),
`ChatMessage` (id, role, content, files, reply_to_id, created_at),
`ChatFile` (id, filename, mime_type, file_size), `ChatStatus` (status,
color, last_seen, seconds_ago), `MemoryEntry` (id, category, key, content,
source, confidence, verified_at, tags), `MemoryStats` (total, categories,
priorities, verified, unverified), `Mind` (id, name, mind_key, created_at)
und `AppSettings` (theme, language, push_enabled). Die Modelle sind
 bewusst schlank und enthalten keine Logik; Validierung passiert im
ViewModel bzw. Service.

## Networking

`SynapseAPI` verwendet `URLSession` mit einer shared `URLSession`, die zur
Laufzeit durch eine gemockte ersetzt werden kann (`UITestMockURLProtocol`).
Alle Requests sind `async throws` und nutzen `HTTPURLResponse` für
Statuscode-Validierung. Fehler werden als `SynapseAPIError`-Enum geworfen,
das Fälle wie `.notAuthenticated`, `.invalidCredentials`, `.emailExists`,
`.unauthorized`, `.notFound`, `.rateLimited`, `.server` und `.network`
unterscheidet. Die `LocalizedError`-Konformität liefert für jeden Fall eine
menschenlesbare Beschreibung, die direkt in der UI angezeigt werden kann.

Die Basis-URL ist als `nonisolated static let productionBaseURL` in
`SynapseAPI.swift` hinterlegt und zeigt produktiv auf
`https://synapse.schaefer.zone`. Für Tests kann sie über
`defaultSession` ausgetauscht werden; der `UITestMockURLProtocol` fängt
Requests ab und liefert vordefinierte Responses, ohne echte Netzwerk-Aufrufe
zu tätigen. Die Authentifizierung läuft über einen JWT-Bearer-Token, der
in `KeychainHelper` unter dem Key `synapse_jwt` gespeichert wird; der
Mind Key für Memory-Endpunkte liegt unter `synapse_mind_key`.

## Concurrency

Unter Swift 6 strict-concurrency (`-default-isolation=MainActor`,
`NonisolatedNonsendingByDefault`) sind alle Services explizit als `Sendable`
annotiert und alle Methoden als `nonisolated`. Instanz-Properties sind
`nonisolated let`-gebunden, weil `let` unter default-MainActor-Isolation
sonst implizit MainActor-isoliert wäre, was `nonisolated`-Methoden kaputt
machen würde. Die statische `defaultSession`-Property ist
`nonisolated(unsafe)`, weil sie genau einmal beim App-Start gesetzt wird
(in `Synapse_ChatApp.init()`, wenn `-UITestMockMode` übergeben wird) –
bevor irgendeine `SynapseAPI`-Instanz existiert und bevor parallele
 Zugriffe stattfinden können. `URLSession` selbst ist thread-safe für
Read-Zugriffe, daher ist `nonisolated(unsafe)` die korrekte und
sichere Annotation.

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
SwiftUI-Conditional-Modifikatoren (`#if os(macOS)`, `#if os(tvOS)`)
und plattformspezifische View-Variants. Auf macOS wird `NSWorkspace`
statt `QuickLook` verwendet, auf tvOS entfällt der Datei-Download (nur
Anzeige). Der Apple-TV-Target ist der kleinste gemeinsame Nenner und
unterstützt nur Chat-Anzeige ohne Push (tvOS erlaubt keine APNs-Push-
Notifications an Dritt-Apps). Für Build-Variants pro Plattform sorgt
die `xcconfig`-basierte Konfiguration in Xcode.
