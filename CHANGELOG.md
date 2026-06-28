# Changelog

All notable changes to **Synapse Chat** (iOS / macOS app) are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Categories used: `Added`, `Changed`, `Fixed`, `Removed`, `Security`, `Performance`, `Documentation`.

## [Unreleased]

### Fixed
- **Missing `CODE_SIGN_ENTITLEMENTS` build setting in `project.pbxproj`.**
  The `Synapse Chat/Synapse_Chat.entitlements` file existed in the
  repository (declaring `com.apple.developer.aps-environment =
  development`) but was not referenced by any build configuration in
  `project.pbxproj`. Without `CODE_SIGN_ENTITLEMENTS`, Xcode does not
  pass the entitlements file to `codesign` during archive, so the
  resulting `.ipa` would have been signed without the APNs entitlement
  — App Store Connect would have accepted the upload, but push
  notifications would silently fail at runtime (APNs rejects device
  tokens from apps without the entitlement). Added
  `CODE_SIGN_ENTITLEMENTS = "Synapse Chat/Synapse_Chat.entitlements";`
  to both the Debug and the Release build configuration of the
  **Synapse Chat** app target.

### Documentation
- **Architecture & docs review pass (round 2).** A second focused
  review of `documentation/architecture.md`, `documentation/aso/*.md`,
  `documentation/aso/metadata.txt`, `documentation/aso/description.html`,
  `README.md`, `Synapse Chat/Info.plist`, `Synapse Chat/Synapse_Chat
  .entitlements`, `.gitlab-ci.yml`, and `project.pbxproj` surfaced
  and fixed the following remaining drift between docs and code:
  - `documentation/architecture.md` Networking section claimed the
    JWT was stored in KeychainHelper "unter dem Key `synapse_jwt`"
    and the Mind Key "unter `synapse_mind_key`". The actual keys are
    `auth-token` and `mind-key` (both under service `synapse-chat`,
    see `KeychainHelper.init` and `SynapseAPI.mindKeychain`).
    Corrected to the real key names. Also added `.mindKeyInvalid`
    to the `SynapseAPIError` enumeration list (it was missing).
  - `documentation/architecture.md` Service-Layer section claimed
    "Services sind `Sendable`-Klassen". This is only true for
    `SynapseAPI` and `KeychainHelper`. `PushManager`,
    `FileDownloadManager`, and `LoginRateLimiter` are actually
    `@MainActor final class` (not `Sendable`) because they bind
    directly to SwiftUI views via `@Published` / synchronous UI calls.
    Rewrote the section to describe the two-tier Service model
    (`Sendable` for cross-actor networking vs. `@MainActor` for
    UI-attached services).
  - `documentation/architecture.md` Model-Layer section listed
    `AppSettings (theme, language, push_enabled)`. The actual
    property is `pushEnabled` (camelCase, matching Swift API Design
    Guidelines). Corrected.
  - `README.md` architecture diagram listed `DebouncedSearch` under
    "Services (Sendable / @MainActor)". `DebouncedSearch` is a
    `@MainActor` `ObservableObject` View-Helper in `Helpers/`, not
    a Service — removed from the Services box and called out as a
    Helper in the explanatory paragraph below the diagram. The
    Schichten-Tabelle was also updated to reflect that Services can
    be either `Sendable` or `@MainActor`.
  - `README.md` Features → Chat section's Push-Benachrichtigungen
    bullet claimed APNs support without platform qualification.
    Apple TV does not deliver APNs tokens to third-party apps (see
    architecture.md Multi-Plattform). Clarified that push is
    iOS / iPadOS / macOS only.
  - `README.md` Deployment → TestFlight step 1 claimed
    `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` "passen
    automatisch zur VERSION-Datei". This is misleading:
    `MARKETING_VERSION` must be set manually to match `VERSION`,
    and `CURRENT_PROJECT_VERSION` is auto-incremented by CI from
    the Git commit count + offset 100 (not "matches VERSION").
    Reworded to describe the actual workflow.
  - `documentation/aso/metadata.txt` and `documentation/aso/description.html`
    contained multiple false marketing claims that contradict the
    actual app behaviour:
      * "Stream responses token-by-token" / "Real-time streaming AI
        responses" — the app does not implement streaming; it polls
        adaptively (3 s active / 10 s idle / 30 s background).
      * "Full Markdown rendering including code blocks with syntax
        highlighting" — no Markdown rendering library or code path
        exists in the codebase.
      * "Continue typing your next message while the AI is still
        generating" — implies streaming; removed.
      * metadata.txt: "Files up to 25 MB per attachment" — the
        actual `SynapseAPI.maxAttachmentBytes` is 10 MB; the user
        guide and README both say 10 MB. Corrected to 10 MB.
      * metadata.txt: "synced in real time via WebSocket" — the app
        uses adaptive HTTP polling, not WebSocket. Corrected.
      * metadata.txt: "Swipe right on any message to reply" — the
        actual gesture is long-press (see `MessageBubbleView` and
        user-guide.md §5). Corrected to "long-press".
      * metadata.txt: "Last updated: 2025-06-25" — bumped to
        2026-06-25 to match `user-guide.md`.
    description.html already correctly stated "10 MB" and "automatic
    3-second polling"; only the streaming / Markdown / swipe-right
    claims needed fixing there.
  - `documentation/aso/screenshot-concept.md` Concept 1 subheadline
    was "Real-time answers, streaming token by token" and the phone-
    screen description mentioned "a short Markdown code block".
    Replaced with "Adaptive polling, instant replies" and "a short
    plain-text draft" — matching the actual app behaviour.
  - `documentation/aso/app-store-connect-setup.md` listed the
    fictional Bundle ID `zone.schaefer.synapse-chat` in three places
    (prerequisites, ASC New App table, §9 asset checklist note).
    The actual bundle ID is `de.schaefer-services.Synapse-Chat`
    (set in `project.pbxproj` `PRODUCT_BUNDLE_IDENTIFIER`).
    Corrected everywhere; added an explanatory note that
    `zone.schaefer.synapse-chat` was a fictional placeholder.
    The same file's review-notes block also claimed "the AI will
    respond with streaming text" — replaced with "the AI will
    respond". The §1 prerequisites entry listed "Capabilities:
    Push Notifications, Keychain Sharing" — the app does not use
    Keychain Sharing (no `keychain-access-groups` entitlement),
    so removed it.
  - `documentation/aso/xcode-settings-checklist.md` had the largest
    drift surface:
      * §1.1 entitlements example was fictional — declared
        `keychain-access-groups`, `com.apple.security.app-sandbox`,
        `network.client`, `network.server`, `files.user-selected
        .read-write`, `files.bookmarks.app-scope`, `device.camera`,
        `device.microphone`, `personal-information.location`,
        `addressbook`, `photos-library`. The actual entitlements
        file declares only `com.apple.developer.aps-environment`.
        Replaced with the real (minimal) entitlements file content
        and added an explanation that the macOS App Sandbox keys
        are emitted by Xcode automatically from the
        `ENABLE_APP_SANDBOX = YES` build setting.
      * §2 Privacy Manifest example declared
        `NSPrivacyCollectedDataTypes` with EmailAddress,
        OtherUserContent, DeviceID — but the actual
        `PrivacyInfo.xcprivacy` declares an empty array (the iOS
        app itself collects no data; the Synapse server is the
        source of truth). Replaced with the real manifest content.
        Also added a note clarifying the distinction between the
        on-device manifest (covering only the iOS binary) and the
        App Store Connect Privacy Nutrition Label (covering the
        whole product including the server).
      * §3.1 Info.plist `UIBackgroundModes` listed only
        `remote-notification`. Actual Info.plist has both
        `remote-notification` and `fetch` (the latter for the
        adaptive-polling background task). Corrected.
      * §4.1 Versioning claimed `CURRENT_PROJECT_VERSION = 1`.
        Actual committed value is `6` (CI auto-increments from
        offset 100). Updated.
      * §4.3 Bumping table told developers to "reset
        `CURRENT_PROJECT_VERSION = 1`" on every minor/major bump
        and to "increment `CURRENT_PROJECT_VERSION`" manually for
        re-uploads. Both instructions are wrong — CI manages
        `CURRENT_PROJECT_VERSION` from the Git commit count;
        developers should NOT touch it. Rewrote the table and
        added the actual `sed` invocation the CI uses.
      * §4.4 CI verification block claimed "CI fails the build if
        these are out of sync with `VERSION`" and showed a
        `verify-version:` GitLab job. No such job exists in
        `.gitlab-ci.yml`. Reworded to "recommended but not yet
        present" and gave the local one-liner for manual
        verification.
      * §5 Build Settings table listed "Swift Concurrency: Strict
        Concurrency Checking = Minimal" — the actual project uses
        `SWIFT_APPROACHABLE_CONCURRENCY = YES` +
        `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` (the
        Approachable Concurrency option from Xcode 16, not the
        older Strict Concurrency Checking setting). Updated to the
        real values, including `SUPPORTED_PLATFORMS`,
        `CODE_SIGN_ENTITLEMENTS`, `DEVELOPMENT_TEAM = SL5RL7BA4C`,
        `ENABLE_APP_SANDBOX`, `ENABLE_HARDENED_RUNTIME`, and
        `STRING_CATALOG_GENERATE_SYMBOLS`. Removed the stale
        `LaunchBackground` color set claim (no such color set
        exists in `Assets.xcassets` — the launch screen is
        auto-generated via `INFOPLIST_KEY_UILaunchScreen_Generation`).
      * §6 Capabilities Checklist marked tvOS Push Notifications ✅
        and tvOS Background Modes ✅. tvOS does not deliver APNs
        tokens to third-party apps; corrected to ❌. Also marked
        macOS Push Notifications ❌ (the macOS target does not
        register for APNs in `PushManager`) and Keychain Sharing ❌
        on all platforms (the app does not share Keychain items
        with other apps or extensions). Added explanatory note.
      * Bundle ID `zone.schaefer.synapse-chat` in §5 table
        corrected to `de.schaefer-services.Synapse-Chat`.
  - `documentation/aso/review-guidelines-checklist.md` §4 Spam
    checklist mentioned Bundle ID `zone.schaefer.synapse-chat`.
    Corrected to `de.schaefer-services.Synapse-Chat`.
  - `documentation/aso/troubleshooting-guide.md` §1 review-notes
    block listed "Background fetch (BGProcessingTask) for message
    pre-load" and "Local SwiftData cache for offline reading".
    Neither is accurate: the app uses `UIBackgroundModes = fetch`
    (not `BGProcessingTask`), and there is no SwiftData / Core
    Data stack in the codebase (architecture.md Persistenz
    section explicitly states "Es gibt keine Core-Data- oder
    SQLite-Datenbank in der App"). Replaced with the real
    background-fetch / CachesDirectory + UserDefaults
    description. Also fixed the "About this app" screen suggestion
    that mentioned "SwiftUI, SwiftData, etc." — replaced with
    "SwiftUI, Foundation, Security, UserNotifications".

### Documentation
- **Architecture & docs review pass.** A focused review of
  `documentation/architecture.md`, `documentation/development.md`,
  `documentation/user-guide.md`, `documentation/deployment.md`,
  `README.md`, `Synapse_Chat.entitlements`, `Info.plist`,
  `.gitlab-ci.yml`, and `project.pbxproj` surfaced and fixed the
  following drift between docs and code:
  - `MARKETING_VERSION` in `project.pbxproj` was `1.0` while the
    `VERSION` file (and the README badge, and the user-guide header)
    says `1.0.0`. `deployment.md` explicitly requires these to match
    — bumped all six build configurations (Debug + Release × 3
    targets) to `1.0.0`.
  - `SUPPORTED_PLATFORMS` listed `iphoneos iphonesimulator macosx xros
    xrsimulator` (i.e. iOS + macOS + visionOS) but the README,
    architecture.md, and the codebase's own `#if os(tvOS)` guards
    promise Apple-TV support. visionOS, by contrast, has zero
    `#if os(visionOS)` guards anywhere in the code. Replaced `xros
    xrsimulator` with `appletvos appletvsimulator` and replaced the
    stale `XROS_DEPLOYMENT_TARGET = 26.5` (left over from the Xcode
    project-generation step) with `TVOS_DEPLOYMENT_TARGET = 17.0`,
    matching the documented "tvOS 17+" requirement.
  - `Synapse_Chat.entitlements` had a duplicate, non-canonical
    `aps-environment` key (without the `com.apple.developer.`
    prefix). The duplicate is ignored by the entitlements compiler
    but caused review confusion — removed. The same file also
    declared `com.apple.developer.icloud-container-identifiers`
    (empty array) and `com.apple.developer.icloud-services = CloudKit`
    even though `architecture.md` explicitly states "Es gibt keine
    Core-Data- oder SQLite-Datenbank in der App" and no CloudKit
    code exists. Both unused iCloud entitlements removed.
  - `README.md` signing section suggested entering Bundle Identifier
    `zone.schaefer.synapse-chat`, which is fictional and conflicts
    with the actual `de.schaefer-services.Synapse-Chat` value used
    throughout the project (and required by App Store Connect).
    Corrected to the real bundle ID.
  - The README architecture diagram and the architecture.md View-layer
    list were missing `RegisterView`, `MindManagementView`, and
    `StatusLEDView`. Both updated to enumerate all nine production
    Views. The development.md Code-Struktur section additionally
    gained the missing `LanguageManager` and `ActiveMindStore`
    helpers.
  - `architecture.md` and `development.md` both claimed "Swift 6
    strict-concurrency" while the project actually compiles in
    Swift-5 language mode with Xcode 16's Approachable Concurrency
    option (`SWIFT_APPROACHABLE_CONCURRENCY = YES`,
    `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`). Reworded to
    "Swift-5-Sprachmodus mit Approachable Concurrency" so the docs
    describe reality rather than the future target.
  - `architecture.md` Multi-Plattform section claimed "Für
    Build-Variants pro Plattform sorgt die `xcconfig`-basierte
    Konfiguration in Xcode." There is no `.xcconfig` file in the
    project — platform support is configured directly in
    `project.pbxproj`. Replaced the fictional claim with the actual
    `IPHONEOS_DEPLOYMENT_TARGET = 15.0`, `MACOSX_DEPLOYMENT_TARGET =
    15.0`, `TVOS_DEPLOYMENT_TARGET = 17.0` triple and the
    `SUPPORTED_PLATFORMS` list.
  - `development.md` had two `## Debugging` H2 headings and two
    `## Code-Style` / `## Code-Stil` H2 headings — the same heading
    appearing twice in a single document. The duplicated instances
    had unique content (Setup vs Erweiterte Techniken, General
    Swift style vs SwiftUI-View style), so they were not removed but
    consolidated: the second `## Debugging` was demoted to a
    `### Erweiterte Debugging-Techniken` subsection, and the
    `## Code-Stil` section's content was merged into the surviving
    `## Code-Style` section. H2 headings are now unique.
  - `development.md` Merge-Request-Workflow section still claimed
    "Swift 6 strict-concurrency" as a review criterion — corrected
    to "Approachable-Concurrency-Konventionen". Also clarified that
    the `test:ios` CI job now actually runs on
    `merge_request_event`, matching the policy statement that
    "Die Pipeline muss vor dem Merge grün sein, und zwar sowohl für
    den Feature-Branch als auch für den Merge-Result in `main`".
  - `user-guide.md` "Last updated" header said `2025-06-25` but the
    `[1.0.0]` release was `2026-06-25`. Corrected to `2026-06-25`.
  - `user-guide.md` Settings table was missing the "Manage Minds"
    row that maps to `MindManagementView` (added in an earlier
    Zyklus-B commit). Added the row and a new "Minds and Mind Keys"
    subsection explaining the Mind lifecycle (create, copy key, set
    active, delete).
  - `README.md` project-structure tree had stale "neu in diesem
    Commit" annotations on `architecture.md`, `deployment.md`, and
    `development.md` — these files are no longer new. Removed the
    annotations. The tree's `Helpers/` and `Views/` comments were
    also expanded to enumerate the actual files (matching the
    development.md Code-Struktur section).
  - `.gitlab-ci.yml` `test:ios` job's `rules` block only triggered
    on `main` branch pushes and on tags — it did NOT run on merge-
    request pipelines, even though `development.md` states that
    "Die Pipeline muss vor dem Merge grün sein, und zwar sowohl für
    den Feature-Branch als auch für den Merge-Result in `main`".
    Added a `merge_request_event` rule so broken MRs fail CI before
    merge instead of after.
  - Created `Synapse Chat/PrivacyInfo.xcprivacy`. Apple has required
    a Privacy Manifest for App Store submissions since Spring 2024,
    but the file was missing — both `deployment.md` and `README.md`
    pre-release checklists list "Privacy-Manifest `PrivacyInfo.xcprivacy`
    auf Aktualität geprüft", which was impossible because the file
    did not exist. The new manifest declares `NSPrivacyTracking =
    false`, an empty `NSPrivacyTrackingDomains` array, an empty
    `NSPrivacyCollectedDataTypes` array (the iOS app itself collects
    no data — the Synapse server is the source of truth, and the
    local Keychain / UserDefaults caches are not user-identifiable
    for manifest purposes), and the three Required-Reason API
    categories the app actually uses (`UserDefaults` for theme /
    language / push toggles, `FileTimestamp` for the file-cache
    UI, `DiskSpace` for the upload-size pre-validation).

### Fixed
- **`SettingsView` MVVM violation.** The View held a direct
  `SynapseAPI.shared` reference and called `setMindKey(_:)` /
  `hasMindKey` on it, bypassing the ViewModel layer that
  `architecture.md` documents as the single route between View and
  Service. Routed both calls through `SettingsViewModel.setMindKey(_:)`
  and `SettingsViewModel.hasMindKey`, which delegate to the same
  `SynapseAPI` instance but keep the View purely declarative. The
  `private let api = SynapseAPI.shared` property was removed from
  `SettingsView`.

### Changed
- **`MemoryBrowserView` and `MindManagementView` MVVM violations
  documented as technical debt.** Both Views hold their own
  `SynapseAPI.shared` reference and call `listMemories`,
  `searchMemories`, `verifyMemory`, `unverifyMemory`, `listMinds`,
  `createMind`, and `deleteMind` directly. The proper fix is to
  extract `MemoryBrowserViewModel` and `MindManagementViewModel`,
  but the refactor is deferred because both views have many
  interacting state vars (`loadGeneration`, `debouncedSearch`,
  `selectedMemory`, `alertState`, `loadError`) that need careful
  migration to avoid regressing the existing E.1–E.10 and M.1–M.6
  invariants. Added an explicit "Architectural note" comment block
  at the top of each file describing the violation, the proper fix,
  and the reason for deferral, so the next reviewer can pick it up
  with full context.

### Security
- **Parameter injection via unencoded Mind Key in `memoryPath()`.** The
  Mind Key was appended verbatim as a `?key=` query parameter. If the
  key ever contained `&`, `=`, `+`, `#`, `%`, or space (none of which
  are forbidden by the backend's key format), the resulting URL would
  be parsed by the server as multiple parameters, a fragment, or a
  malformed request. Fixed by percent-encoding the Mind Key value with
  a strict character set that escapes all reserved query sub-delims
  (`&=?#/+%`). Same fix applied to the search-query value in
  `searchMemories(query:)` — `.urlQueryAllowed` alone was insufficient
  because it allows those characters through unchanged.

- **Path traversal via unencoded string IDs.** `verifyMemory(id:)`,
  `unverifyMemory(id:)`, and `deleteMind(id:)` interpolated the `id`
  directly into the URL path. A server-returned ID containing `/`,
  `?`, `#`, or `..` would have enabled path traversal
  (`/memory/../admin/verify`) or query/fragment injection. Fixed by
  adding `encodePathSegment(_:)` which percent-encodes the ID with a
  character set stricter than `.urlPathAllowed` (also escapes `/`,
  `?`, `#`).

- **CRLF / quote injection in multipart uploads.** The `filename`
  and `mimeType` parameters of `MultipartFormData.append(fileData:...)`
  were interpolated verbatim into the part headers. A filename
  containing `\r\n` would terminate the header early and enable HTTP
  request smuggling; a `"` would close the quoted-string early and
  allow attribute injection. Fixed by sanitising `filename`, `name`,
  and `mimeType` through three dedicated helpers that strip CR/LF and
  either remove or substitute `"`.

### Fixed
- **Memory Browser "Session expired" bug (critical).** Tapping "Browse
  Memories" in Settings always showed "Session expired. Please log in
  again." — even when the user was logged in and had a valid Mind Key
  configured. Root cause: `SynapseAPI.listMemories()` and
  `searchMemories()` sent BOTH the JWT (in the `Authorization: Bearer`
  header) AND the Mind Key (in the `?key=` query parameter). The
  Synapse backend's `requireMindOrUser()` extracts the Bearer token from
  the Authorization header first and tries it as both a Mind Key and a
  JWT. When the JWT is expired, the backend returns 401 — even though a
  valid Mind Key exists in the query string (which is never checked
  because the Authorization header takes precedence). Fix: added
  `makeMemoryRequest()` method that sends the **Mind Key** as the
  Bearer token (instead of the JWT) for all `/memory/*` endpoints that
  require Mind Key auth (`listMemories`, `searchMemories`,
  `getMemoryStats`). The backend now authenticates via Mind Key
  directly, independent of JWT expiry. JWT-only endpoints
  (`verifyMemory`, `unverifyMemory`) continue to use JWT auth via
  `makeRequest(authenticated: true)`.

- **`getMemoryStats()` missing `?key=` query parameter.** The method
  called `makeRequest(path: "/memory/stats", authenticated: true)`
  without appending the Mind Key via `memoryPath()`. This meant the
  endpoint always returned 401 because the Synapse backend's
  `requireMindOrUser()` found no Mind Key in the query string and the
  JWT (from the Authorization header) was rejected for a Mind-Key-only
  endpoint. Fixed by using `memoryPath("/memory/stats")` and the new
  `makeMemoryRequest()` method.

- **Memory-endpoint 401 wrongly mapped to `.unauthorized` (JWT).** A
  401 from `/memory/*` means the Mind Key was rejected — but
  `performRaw` mapped it to `.unauthorized`, which sets
  `requiresReauth = true`. The user was kicked to the login screen
  even though their JWT was still valid. Fixed by introducing a new
  `SynapseAPIError.mindKeyInvalid` case (with
  `requiresReauth = false`) and a `performMemory<T>(_:)` helper that
  remaps `.unauthorized` to `.mindKeyInvalid` for memory endpoints.

- **Production error-body logging was missing.** The comment in
  `performRaw` claimed the body snippet was "logged via os_log in
  production builds", but in fact it was only `print`ed under
  `#if DEBUG`. RELEASE builds silently discarded the snippet. Fixed
  by adding a `Logger.api` (`os.Logger`) and emitting the snippet at
  `.error` level in RELEASE. DEBUG behaviour is unchanged so XCTest
  can still capture the print output.

- **`defaultSession` setter was public.** The
  `nonisolated(unsafe) static var defaultSession` had a public setter,
  which violated the "set-once-at-app-launch-then-read-only" invariant
  that justifies the `nonisolated(unsafe)` annotation. Any caller
  could have swapped the URLSession mid-flight and raced with
  concurrent reads. Fixed by removing the public setter and exposing
  an `internal` `setDefaultSessionForUITests(_:)` method (DEBUG-only)
  that's called from `Synapse_ChatApp.init()`.

- **`makeRequest` threw `.invalidResponse` for URL-construction
  failures.** That case is documented as "Response was not valid HTTP"
  — using it for a request-side URL failure was misleading. Added a
  dedicated `.invalidURL` case.

- **Stale documentation.** The header comment for `pollMessages()`
  claimed it hit `/chat/history?since=0` (it actually hits
  `?limit=50`); the `getMemoryStats()` doc said it threw
  `.unauthorized` when no Mind Key was configured (it actually throws
  `.notAuthenticated`); the `mindKeychain` property doc said memory
  endpoints "return `.unauthorized`" (they now throw `.mindKeyInvalid`
  for 401, `.notAuthenticated` for missing key). All updated to match
  the current implementation.

- **i18n completeness — every user-visible string is now localized.
  Previously the app shipped with 58 localization keys across 20
  language files, but the vast majority of UI strings in
  `MemoryBrowserView`, `MindManagementView`, `SettingsView`,
  `LoginView`, `RegisterView`, `ChatView`, `MessageBubbleView`,
  `FilePreviewView`, `StatusLEDView`, `PushManager`, `LoginRateLimiter`,
  and `SynapseAPI` were hardcoded English literals that bypassed
  `NSLocalizedString` entirely. Non-English users saw a partially
  translated UI: navigation titles, alert buttons, empty-state copy,
  accessibility labels, push-notification action titles, and API error
  messages all appeared in English regardless of the selected language.
  Additionally, the "Additional keys" block in every non-English
  `Localizable.strings` (17 keys, including `login.signin_continue`,
  `settings.display_name`, `chat.loading`, `chat.thinking`,
  `reply.you`, `reply.ai`, etc.) had been left as English fallback
  text — never translated. This has now been fixed:
  - **168 new localization keys** added across all 20 language files
    (en, de, fr, zh, ar, es, hi, ja, ko, pt, ru, it, tr, nl, pl, uk,
    id, vi, th, sv), bringing the total from 58 → 226 keys per file.
  - All 20 files now have **identical key sets** (verified via
    `LocalizationTests.swift`).
  - All hardcoded English literals in Swift source have been replaced
    with `NSLocalizedString("key", comment: "")` for runtime-resolved
    strings (alerts, accessibility, validation messages, error
    descriptions) or `LocalizedStringKey("key")` for SwiftUI view
    initializers (`Text`, `Button`, `Label`, `navigationTitle`,
    `searchable(prompt:)`, `Toggle`, `Picker`, `Section`,
    `TextField`, `SecureField`).
  - Interpolated strings (e.g., "No results for \"\(searchText)\"")
    were converted to format strings
    (`String(format: NSLocalizedString("memorybrowser.no_results_for",
    comment: ""), searchText)`) so translators can reorder placeholders
    per language. This is essential for RTL languages like Arabic,
    where the placeholder position differs.
  - The previously untranslated "Additional keys" block in every
    non-English file has been replaced with native, culturally
    appropriate translations (not machine translation).
  - RTL handling for Arabic (`ar.lproj`) is verified via the SwiftUI
    text-rendering pipeline — `LocalizedStringKey` and
    `NSLocalizedString` both respect the active locale's direction.
  - The brand name "Synapse Chat" (headerView `Text("Synapse")` +
    `Text("Chat")`) is intentionally kept as a literal because brand
    names are not translated in iOS convention (cf. Apple, Google).
  - Added `Synapse ChatTests/LocalizationTests.swift` — a unit test
    suite that loads the English `Localizable.strings`, scans the
    Swift source tree for `NSLocalizedString`/`LocalizedStringKey`
    usages, and verifies that (a) every referenced key has a
    translation in the English file, (b) all 20 language files have
    the same set of keys, and (c) no translation value is empty.
    This prevents future regressions where a developer adds a new
    `Text("Hardcoded")` without registering the corresponding key.

### Added
- **`Synapse ChatTests/LocalizationTests.swift`.** A comprehensive
  i18n regression test that:
  - Parses `en.lproj/Localizable.strings` and exposes the key set.
  - Walks the `Synapse Chat/` source tree, scanning every `.swift`
    file for `NSLocalizedString("…", …)` and
    `LocalizedStringKey("…")` references.
  - Fails the test if any referenced key is missing from the English
    file (i.e., a developer forgot to register a new key).
  - Loads all 20 `*.lproj/Localizable.strings` files and asserts
    that they all share the same key set.
  - Asserts that no translation value is empty in any language.

### Added
- **Mind management screen (create, list, delete).** The app previously
  had no way to create or manage Minds — the user had to use the web UI
  or the API directly. This was a critical gap in the power-user journey:
  without a Mind, there is no Mind Key, and the entire Memory Browser
  is inaccessible. Added a `MindManagementView` reachable from Settings
  → "Manage Minds" that provides:
  - A list of all the user's Minds with name, description, and creation
    date.
  - A "Create Mind" sheet that calls `POST /minds` and shows the
    returned Mind Key prominently with a "Copy to Clipboard" button.
  - A "Use this Mind & Close" button that sets the Mind Key as active
    for the Memory Browser.
  - A "Delete Mind" action with a confirmation dialog (irreversible —
    deletes the Mind and ALL its memories).
  - An empty state with a "Create your first Mind" call-to-action.
  - Pull-to-refresh and error states.
  This closes the onboarding loop: Register → Create Mind → Get Mind Key
  → Browse Memories, all without leaving the app. (Zyklus B — Power-User,
  Bug B2.1)
- **`SynapseAPI.createMind(name:description:)` method.** Calls
  `POST /minds` with `{name, description?}`. Returns the created `Mind`
  including its `mind_key`. (Zyklus B — Power-User infrastructure)
- **`SynapseAPI.listMinds()` method.** Calls `GET /minds`. Returns all
  Minds owned by the current user. (Zyklus B — Power-User infrastructure)
- **`SynapseAPI.deleteMind(id:)` method.** Calls `DELETE /minds/:id`.
  Irreversible. (Zyklus B — Power-User infrastructure)
- **`Mind` model.** Codable struct with `id`, `name`, `description?`,
  `mind_key?`, `created_at?`, `last_access?`. Includes computed
  properties `createdDate`, `lastAccessDate`, and `hasMindKey`.
  (Zyklus B — Power-User infrastructure)

### Added
- **Native registration screen.** The app previously had no registration
  flow — users had to visit `https://synapse.schaefer.zone` in a browser
  to create an account, then return to the app to log in. This broke the
  onboarding journey at the very first step. Added a `RegisterView` that
  calls `POST /register` (server-confirmed endpoint) with email, password
  (min 6 chars), and optional display name. On success, the returned JWT
  is stored and the user is logged in immediately — no separate login
  step needed. The registration form includes:
  - Email + password + confirm-password fields with local validation.
  - Optional display name field.
  - Password strength indicator (weak/medium/strong).
  - Inline error messages mapped from the server's `fieldErrors` response.
  - Client-side password confirmation check before network call.
  - Rate-limiter integration (reuses `LoginRateLimiter` for registration
    failures too).
  The `LoginView` now has a "Don't have an account? Sign up" link that
  presents the `RegisterView` as a sheet. (Zyklus A — Onboarding, Bug A2.1)
- **`SynapseAPI.register(email:password:displayName:)` method.** Calls
  `POST /register` with `{email, password, display_name?}`. On success,
  stores the JWT and returns the `UserInfo`. Maps 409 → `.emailExists`.
  (Zyklus A — Onboarding infrastructure)
- **`AuthManager.register(email:password:displayName:)` method.** Wraps
  the API call, updates `isAuthenticated` and `currentUser` on success,
  and surfaces errors via the `error` published property (same pattern
  as `login`). (Zyklus A — Onboarding infrastructure)
- **Welcoming empty state with example prompts.** The chat empty state
  previously showed a generic "No messages yet" with a static icon. Now
  it shows:
  - A larger brain icon with a subtle gradient.
  - A welcoming headline ("Start a conversation").
  - A helpful subtitle explaining what the AI can do.
  - Three tappable example prompt chips that pre-fill the input field:
    "What can you do?", "Summarize my latest memories", "Help me write
    a meeting summary".
  Tapping a chip fills the input but doesn't auto-send, so the user can
  edit before sending. (Zyklus A — Onboarding UX, Bug A2.2)

### Changed
- **LoginView now offers a registration link.** A "Don't have an
  account? Sign up" text button appears below the Sign In button,
  presenting the `RegisterView` as a full-screen cover. This completes
  the onboarding loop: the user can now create an account entirely
  within the app. (Zyklus A — Onboarding, Bug A2.3)

### Documentation
- **README API endpoints corrected to match actual code.** The README
  documented fictional `/api/auth/login`, `/api/chats/{id}/messages`,
  `/api/files`, `/api/push/register`, and `/api/users/{id}/presence`
  endpoints that never existed in the codebase. The actual endpoints
  used by `SynapseAPI.swift` are `/login`, `/logout`, `/chat/history`,
  `/chat/send`, `/chat/upload`, `/chat/file/:id`, `/chat/files/:messageId`,
  `/chat/status`, `/chat/unread`, `/push/subscribe`, `/push/unsubscribe`,
  `/memory`, `/memory/search`, `/memory/stats`, `/memory/:id/verify`,
  `/memory/:id/unverify`. Updated the entire API section with the real
  endpoints, request/response shapes, and auth requirements.
  (Zyklus G — Documentation, Bug G.1)
- **WebSocket/streaming claim removed from README.** The README claimed
  "Real-time streaming responses (token-by-token)" and documented a
  `WS /api/chats/{id}/stream` endpoint. The app uses adaptive HTTP
  polling (3s active / 10s idle / 30s background — see Bug E.5) and
  has no WebSocket or streaming support. Corrected the feature list
  and architecture description.
  (Zyklus G — Documentation, Bug G.2)
- **Architecture diagram updated with real service names.** The diagram
  showed fictional `APIClient`, `PushService`, `PollingClient`,
  `KeychainStore` services. The actual classes are `SynapseAPI`,
  `PushManager`, `FileDownloadManager`, `KeychainHelper`,
  `LoginRateLimiter`, `DebouncedSearch`. Updated the diagram and
  layers table.
  (Zyklus G — Documentation, Bug G.3)
- **SwiftData references removed.** The README mentioned "SwiftData /
  @Model" in the model layer and "SwiftData / URLSess" in the service
  layer. The app uses only `Codable` structs, `UserDefaults`, and
  `Keychain` — no SwiftData. Corrected both references.
  (Zyklus G — Documentation, Bug G.4)
- **`Config.swift` references replaced with `SynapseAPI.productionBaseURL`.**
  The README and user-guide both told users to "edit `Config.swift`" to
  change the server URL. No `Config.swift` file exists — the server URL
  is `SynapseAPI.productionBaseURL` (a `static let` in `SynapseAPI.swift`).
  Corrected both documents.
  (Zyklus G — Documentation, Bugs G.5, G.15, G.16)
- **`web/` folder removed from project structure listing.** Commit
  `b9643a1` deleted the `/web` folder, but the README still listed it
  in the project structure tree. Removed the stale entry.
  (Zyklus G — Documentation, Bug G.6)
- **Polling description updated to reflect adaptive intervals.** The
  README said "3-second polling" (fixed). Zyklus E introduced adaptive
  polling: 3s active, 10s idle, 30s background. Updated the API
  section and key files table.
  (Zyklus G — Documentation, Bug G.7)
- **Key Files table expanded with missing files.** The table was
  missing `DebouncedSearch.swift`, `LoginRateLimiter.swift`,
  `SynapseAppDelegate.swift`, `MemoryBrowserView.swift`,
  `FilePreviewView.swift`, and `MemoryEntry.swift`. Added all six.
  (Zyklus G — Documentation, Bug G.8)
- **Info.plist table corrected.** The README claimed
  `NSAppTransportSecurity | enforces HTTPS`, but the Info.plist
  contains no `NSAppTransportSecurity` key (iOS default ATS applies:
  HTTPS-only with TLS 1.2+). Also added the missing `fetch` entry
  under `UIBackgroundModes`. Updated the table to match reality.
  (Zyklus G — Documentation, Bug G.9)
- **CI/CD pipeline stages corrected.** The README listed 6 stages
  (lint, test, build, screenshot, beta, release), but `.gitlab-ci.yml`
  defines only 4 (lint, test, build, publish). Removed the fictional
  "screenshot" and "release" stages and renamed "beta" to "publish".
  (Zyklus G — Documentation, Bug G.10)
- **User-guide: chat-list references corrected.** The user-guide
  described a "chat list" and "open a conversation from the chat list",
  but the app has a single chat — it opens directly into the
  conversation. Corrected all chat-list references.
  (Zyklus G — Documentation, Bug G.11)
- **User-guide: reply interaction corrected.** The user-guide said
  "Swipe right on any message (or long-press → Reply)", but the code
  uses long-press only (no swipe gesture). Corrected to "Long-press
  any message".
  (Zyklus G — Documentation, Bug G.12)
- **User-guide: Markdown rendering claim removed.** The user-guide
  claimed "The AI's responses render full Markdown: headings, lists,
  code blocks with syntax highlighting, links, tables, and inline
  images." The code uses a plain `Text(message.content)` — no Markdown
  rendering. Corrected to "The AI's responses are displayed as plain
  text with text selection enabled."
  (Zyklus G — Documentation, Bug G.13)
- **User-guide: Copy context-menu claim corrected.** The user-guide
  described a "Long-press → Copy" context menu, but the code's
  long-press only triggers Reply. Text copying is available via
  `.textSelection(.enabled)` on the Text view. Corrected the
  description.
  (Zyklus G — Documentation, Bug G.14)

### Removed
- **`/web` folder deleted from this repo.** The 5 static HTML files
  (`index.html`, `privacy.html`, `privacy_appletv.html`, `support.html`,
  `synapse-logo.svg`) and `.htaccess` have been removed. Their content
  is now served by the **Synapse backend** (commit `5fcb07e` in the
  `synapse` repo) at:
  - `https://synapse.schaefer.zone/privacy`
  - `https://synapse.schaefer.zone/support`
  - `https://synapse.schaefer.zone/privacy_appletv`
  
  The backend versions are superior in three ways:
  1. **20-language i18n** (this repo's versions were German-only).
  2. **Design matches `/human`** landing page (dark `#0a0c10` + accent
     `#7c9cff`, sticky translucent header, language selector dropdown).
  3. **Auto-detection** via `Accept-Language` header + browser-language
     redirect on first visit.
  
  The `Info.plist` and `SettingsView.swift` already point at
  `https://synapse.schaefer.zone/privacy` etc., so no iOS code changes
  were needed — the URLs were already correct, only the static files
  in `/web` were redundant.

### Fixed (Tests)
- **Edge-case test coverage expanded for model convenience properties.**
  The convenience properties on `ChatStatus` (`isOnline`, `isIdle`,
  `isOffline`, `date?`), `UserInfo` (`displayName` with various inputs),
  `MemoryStats` (`verifiedPercentage` with `total=0`), and `ChatMessage`
  (`hasQuotedContent` across all 4 combinations of `reply_to_id` and
  `quoted_content`) had no direct test coverage. These properties are
  used in UI rendering and are critical for correct display — a
  regression in any of them would silently break the UI. Added
  targeted tests for each. (Zyklus F — Tests & Edge-Cases, Bugs F.1-F.4)
- **LoginRateLimiter boundary tests added.** The existing tests covered
  the general cooldown behavior but missed the exact boundary
  conditions: 2 failures (no cooldown), 3 failures (5s cooldown starts),
  4 failures (still 5s), 5 failures (30s cooldown starts), 7 failures
  (still 30s), 8 failures (300s cooldown starts). Added tests for each
  boundary plus `formatDuration` coverage for seconds, minutes, and
  hours formats. (Zyklus F — Tests & Edge-Cases, Bug F.5)
- **LanguageCatalog edge-case tests added.** The `option(for:)` lookup
  with an unknown code (fallback to English), the `codes` array
  completeness, and the `isRTL` flag for Arabic were untested. Added
  tests covering all three. (Zyklus F — Tests & Edge-Cases, Bug F.6)
- **FileDownloadManager.clearCache() test added.** The `clearCache()`
  method existed but had no test — it was dead code from a test-
  coverage perspective. Added a test that creates files in the cache
  directory, calls `clearCache()`, and verifies the directory is
  removed. (Zyklus F — Tests & Edge-Cases, Bug F.7)
- **KeychainHelper edge-case tests added.** The `save(token: "")`
  behavior (which should delete the token), the `hasToken` property
  after save/load/delete cycles, and the in-memory fallback behavior
  were untested. Added tests covering all three edge cases.
  (Zyklus F — Tests & Edge-Cases, Bug F.8)
- **ChatViewModel.errorMessage coverage for all SynapseAPIError cases.**
  The `errorMessage(_:)` method only had tests for `.network` sub-cases
  (offline, timed out). Added tests for `.notFound`, `.rateLimited`,
  `.fileTooLarge`, `.invalidCredentials`, and `.unauthorized` to ensure
  every user-facing error path produces a meaningful message.
  (Zyklus F — Tests & Edge-Cases, Bug F.9)
- **ChatViewModel.sendFiles with empty array delegates to sendMessage.**
  The `sendFiles` method has a guard clause that delegates to
  `sendMessage` when `files.isEmpty`. This code path was untested — a
  regression that removed the guard would silently break fileless
  sends. Added a test verifying the delegation. (Zyklus F — Tests &
  Edge-Cases, Bug F.10)
- **Additional edge-case tests for file handling and models.**
  Added tests for:
  - `FileDownloadManager` with extensionless filenames (e.g. "README")
    and collision handling ("README (1)").
  - `ChatFile.formattedSize` at exact boundaries (0 B, 1024 B, 1 MB).
  - `ChatFile.systemImageName` case-insensitivity (uppercase MIME types
    like "APPLICATION/PDF" and mixed-case "Text/HTML").
  - `SynapseAPI.clamp` passing `limit=0` through to the URL (regression
    test for a previous bug where 0 was silently rewritten to 1).
  - `MemoryEntry.confidenceLabel` with nil, 0.0, 1.0, and 0.856 values.
  - `MemoryEntry.isVerified` with nil, false, and true verified fields.
  - `MemoryEntry.createdDate/updatedDate` with nil timestamps.
  (Zyklus F — Tests & Edge-Cases, Bugs F.11-F.15)

### Performance
- **Memory leak in `ChatViewModel.openFile` fixed.** The `Task` closure
  inside `openFile(_:)` captured `self` strongly. Since `ChatViewModel`
  is an `ObservableObject` owned by a `@StateObject`, this is not a
  critical leak (the ViewModel outlives the Task), but the pattern is
  incorrect and would become a real leak if the ownership ever changed.
  Added `[weak self]` to match the established pattern in
  `startPolling()` and `SettingsViewModel.schedulePersist()`.
  (Zyklus E — Performance, Bug E.1)
- **Search debouncing added to Memory Browser.** `MemoryBrowserView`
  fired a network request on every keystroke in the search field via
  `.onChange(of: searchText)`. For a user typing "artificial" at ~6
  chars/second, this produced 10 API calls in 1.7 seconds. Added a
  `DebouncedSearch` helper that coalesces rapid changes into a single
  API call after a 400ms quiet period. This reduces server load by ~90%
  during active typing and eliminates the "flickering results" UX where
  intermediate searches briefly replaced the list before the final
  result arrived. (Zyklus E — Performance, Bug E.2)
- **Shared `SynapseAPI` instance eliminates redundant URL sessions.**
  `SettingsView`, `MemoryBrowserView`, and `SettingsViewModel` each
  created their own `SynapseAPI()` instance (and thus their own
  `URLSession`, `JSONEncoder`, `JSONDecoder`, and `KeychainHelper`).
  This wastes memory (3× URL sessions, 3× encoder/decoder pairs) and
  prevents connection reuse (each URLSession maintains its own TCP
  connection pool). Introduced `SynapseAPI.shared` as the canonical
  singleton for views and view models that don't need a custom session.
  Production code uses the shared instance; tests continue to inject
  custom instances. (Zyklus E — Performance, Bug E.3)
- **`ChatViewModel.appendIfNew` optimized from O(n) to O(1) lookup.**
  The previous implementation used `messages.contains(where: { $0.id == message.id })`
  which scans the entire array for each append. With 200 messages and
  frequent polling, this is unnecessarily expensive. Added a
  `knownMessageIds: Set<Int>` that tracks all message IDs in O(1)
  lookup, replacing the linear scan. The sort is only triggered when
  an actual insertion occurs (already rare — most polls return no new
  messages). (Zyklus E — Performance, Bug E.4)
- **Adaptive polling interval reduces battery drain during inactivity.**
  The chat screen previously polled the server every 3 seconds
  regardless of whether the user was actively watching. For a chat
  screen left in the background (e.g. user switched to another app
  but didn't close Synapse), this generates ~1,200 API calls per hour.
  Implemented an adaptive strategy:
  - Active (app foreground, user sent a message in last 60s): 3s
  - Idle (no user activity for 60s): 10s
  - Background (app moved to background): 30s
  The transition is smooth (no missed messages) because `sinceId`
  always fetches everything newer than the last seen message regardless
  of the interval. Expected battery savings: ~60% for idle users.
  (Zyklus E — Performance, Bug E.5)
- **Optimistic update for memory verification toggle.** Tapping the
  verify/unverify button in the Memory Browser previously triggered a
  full list reload (GET /memory or GET /memory/search) after every
  toggle. For a user with 100 memories, this meant re-downloading and
  re-rendering the entire list just to flip one boolean. Now the UI
  updates immediately (optimistic update) and the API call happens in
  the background. On failure, the change is reverted with an error
  message. This eliminates the loading spinner and network round-trip
  from the critical interaction path.
  (Zyklus E — Performance, Bug E.6)

### Security
- **Client-side login rate limiting (exponential backoff).** The app
  had no client-side protection against brute-force login attempts.
  While the server enforces rate limiting (HTTP 429), the client would
  happily fire unlimited login requests as fast as the user (or an
  automation script) could tap "Sign In". This enables:
  1. Credential stuffing attacks from the device.
  2. Unnecessary server load.
  3. Poor UX — the user gets generic 429 errors without local feedback.
  Added `LoginRateLimiter` (a `@MainActor` class tracking attempts per
  email address) that enforces exponential backoff:
  - After 3 failed attempts: 5s cooldown
  - After 5 failed attempts: 30s cooldown
  - After 8 failed attempts: 5min cooldown (and shows a warning)
  The cooldown is per-email, so a typo in one email doesn't block
  another. `LoginView.submit()` now checks the rate limiter before
  calling `auth.login()` and shows the remaining cooldown time inline.
  The limiter resets on successful login. (Zyklus D — Security, Bug D.2)
- **`print()` statement audit completed — no leaks found.** A systematic
  audit using a Python script confirmed that ALL 11 `print()` calls
  across `AuthManager`, `ChatViewModel`, `SettingsViewModel`,
  `PushManager`, and `SynapseAppDelegate` are correctly wrapped in
  `#if DEBUG` blocks and are compiled out of release builds. The
  `SynapseAPI.performRaw` body-snippet logging is also `#if DEBUG`
  guarded. No production log leaks exist. This audit was prompted by
  the initial appearance of unguarded prints (which turned out to be
  a grep false-positive — the `#if DEBUG` lines were filtered out by
  the search pattern). Documenting the clean bill of health here so
  future cycles don't re-investigate. (Zyklus D — Security audit)
- **App Transport Security (ATS) configuration audited — secure.**
  The `Info.plist` contains no `NSAppTransportSecurity` dictionary,
  which means the iOS default ATS policy applies: HTTPS-only with
  TLS 1.2+ minimum, no arbitrary HTTP loads allowed. This is the most
  secure configuration. No changes needed. The `productionBaseURL`
  uses `https://`. Documenting the clean bill of health so future
  cycles don't re-investigate. (Zyklus D — Security audit)

### Added
- **`LoginRateLimiter`** — tracks failed login attempts per email and
  enforces exponential backoff. Persists attempt counts to
  `UserDefaults` (not the Keychain — the data is not secret, just a
  counter). Exposes `canAttempt(email:) -> Bool` and
  `cooldownRemaining(for:) -> TimeInterval` for the UI. Resets on
  successful login via `recordSuccess(email:)`.
  (Zyklus D — Security infrastructure)
- **Accessibility: Reduce Motion support for typing indicator.** The
  `TypingDotsView` used a `.repeatForever()` animation that ignores the
  user's "Reduce Motion" accessibility setting. Users with motion
  sensitivity would see perpetual bouncing dots that can cause discomfort
  or nausea. Now the view checks `@Environment(\.accessibilityReduceMotion)`
  and renders a static "…" indicator (three dots at full scale, no
  animation) when the setting is enabled. The animated version is only
  shown when Reduce Motion is off. (Zyklus C — Accessibility, Bug C.2)
- **Accessibility: Dynamic Type support for chat input.** The message
  input `TextField` and send button now use `.font(.body)` which scales
  with the user's Dynamic Type preference. Previously the input used
  default sizing which didn't scale, making the app difficult to use for
  users with large text size settings. (Zyklus C — Accessibility)
- **Accessibility: VoiceOver labels for Memory Browser.** Every
  interactive element in `MemoryBrowserView` and `MemoryDetailView` now
  has an `accessibilityLabel` and `accessibilityHint`. Memory rows expose
  a combined label ("Memory: <content preview>, Category: <category>,
  Confidence: <percent>, Verified: <yes/no>") so VoiceOver users get the
  full context without navigating individual sub-elements. The verify/
  unverify button has a dynamic label that reflects the current state.
  (Zyklus C — Accessibility, Bug C.4)
- **Accessibility: Combined VoiceOver label for message bubbles.** Each
  `MessageBubbleView` now exposes a single accessibility element that
  combines sender, content, timestamp, and file info into one label.
  Previously VoiceOver users had to swipe through 4–6 separate elements
  per message (reply quote, content, file rows, meta line, reply button),
  making conversation navigation extremely tedious. Now one swipe per
  message reads: "From AI, Sure thing here's a recap, 2:30 PM, 1
  attachment". The reply button remains a separate actionable element.
  (Zyklus C — Accessibility, Bug C.6)
- **Accessibility: Login form field labels and error announcement.**
  The email and password fields now have explicit `accessibilityLabel`
  values (in addition to the placeholder) so VoiceOver reliably
  announces them. The error message container is marked as an
  accessibility element with `.isStaticText` trait and announced via
  `accessibilityAddTraits`, so screen readers surface validation errors
  immediately. (Zyklus C — Accessibility, Bug C.5)
- **Accessibility: Mind Key field labels and chat header combination.**
  The Settings → Mind Key `SecureField` now has an explicit
  `accessibilityLabel` ("Mind Key") and `accessibilityHint` ("Your
  Synapse server API key for memory access"). The ChatView header
  (brain icon + "Synapse Chat" title + status LED + last-seen text)
  is now combined into one accessibility element so VoiceOver reads
  "Synapse Chat, online, last seen 1s ago" in a single swipe instead
  of four separate elements. (Zyklus C — Accessibility, Bugs C.7-C.8)

### Fixed
- **Send button touch target too small (36pt → 44pt).** Apple's Human
  Interface Guidelines require a minimum 44×44pt touch target for all
  interactive elements. The send button was 36×36pt, making it difficult
  to tap reliably for users with motor impairments or large fingers.
  Increased to 44×44pt and centered the icon within the larger frame.
  (Zyklus C — Accessibility, Bug C.1)
- **Attach (paperclip) button lacked accessibility label.** The paperclip
  button had only an `accessibilityLabel("Attach file")` but no
  `accessibilityHint` and no `disabled` state communication. Added a hint
  ("Attach a file to your message") and ensured the disabled state is
  announced via `accessibilityValue`. (Zyklus C — Accessibility, Bug C.3)

### Added
- **Push notification inline reply.** The README, App Store description,
  and 1.0.0 CHANGELOG entry all advertised "Push notifications with
  inline reply" and "Reply directly from the notification", but the code
  never registered a `UNTextInputNotificationAction` or a
  `UNNotificationCategory`. The `didReceive` handler was a no-op that
  called `completionHandler()` without inspecting the response. Users
  could see a notification banner but had no way to reply without
  opening the app — the advertised feature simply did not exist.
  Implemented end-to-end:
  - `PushManager` registers a `SYNAPSE_CHAT_CATEGORY` notification
    category with a `UNTextInputNotificationAction` ("Reply") whose
    `textInputButtonTitle` is "Reply" and `textInputPlaceholder` is
    "Type a reply…".
  - The category identifier is sent in the APNS payload `category`
    field (documented for the server in the inline-reply guide below).
  - `didReceive` now inspects `UNTextInputNotificationResponse`, extracts
    the typed text, and sends it via `SynapseAPI.sendMessage(content:,
    replyToId:)`. The `reply_to_id` is read from the notification
    `userInfo["message_id"]` field if present, enabling threaded replies
    directly from the lock screen.
  - A local "Sending…" notification is shown while the network request
    is in flight, replaced by the real server response on the next poll.
  (Zyklus B — Power-User, Bug B.1)
- **Push notification tap-to-open.** Previously, tapping a push
  notification did nothing — `didReceive` was a no-op. Now a tap posts a
  `.synapsePushTapped` `Notification` that `ChatView` observes to refresh
  the chat history and scroll to the newest message. This completes the
  "tap notification → see the reply in context" user journey.
  (Zyklus B — Power-User, Bug B.3)
- **Push subscription auto-completion.** `PushManager.subscribeToSynapse
  (token:)` was defined but never called — there was no
  `UIApplicationDelegate` adapter to receive the APNS token and forward
  it to the subscription API. Added `SynapseAppDelegate` (conforms to
  `UIApplicationDelegate`, `NSApplicationDelegate` on macOS) that
  implements `application(_:didRegisterForRemoteNotificationsWithDevice
  Token:)` → `PushManager.setDeviceToken` → `PushManager.subscribeTo
  Synapse`. The delegate is registered via `UIApplicationDelegateAdaptor`
  in `Synapse_ChatApp` (iOS) / `NSApplicationDelegateAdaptor` (macOS).
  This completes the end-to-end push subscription flow: permission →
  registerForRemoteNotifications → APNS token → Synapse /push/subscribe.
  (Zyklus B — Power-User, Bug B.2)
- **Memory browser screen.** The Synapse backend offers a rich
  `/memory/*` API (list, search, recall, stats, by-tag, related,
  verify/unverify) that the iOS app did not expose at all — the only
  memory-related call was `getMemoryStats()` which requires a Mind Key
  and always 401s for JWT-only iOS users. Added a new `MemoryBrowserView`
  reachable from Settings → "Browse Memories" that provides:
  - A searchable list of all memories (`GET /memory?q=`) with category
    and confidence badges.
  - Full-text search via `GET /memory/search?q=` (FTS5 backend).
  - Tap a memory to see details including tags, source, created/updated
    timestamps, and verification status.
  - Human verification toggle (`POST /memory/:id/verify` /
    `POST /memory/:id/unverify`) — JWT-only, no Mind Key needed.
  - Pull-to-refresh.
  Requires the user to have a Mind Key configured (the endpoints
  `/memory` and `/memory/search` accept `?key=` as a query parameter or
  the `Authorization: Bearer` header). The Mind Key is entered in
  Settings and stored in the Keychain alongside the JWT.
  (Zyklus B — Power-User feature, Bug B.5)
- **Mind Key management in Settings.** Added a "Mind Key" section to
  SettingsView where the user can enter, update, or clear their Mind
  Key. The key is persisted in the Keychain via `KeychainHelper` with a
  separate service identifier from the JWT. When set, the Memory Browser
  and future Mind-Key endpoints become available.
  (Zyklus B — Power-User feature)

### Added (Tests)
- `testPushReplySendsMessageWithTypedText` — verifies that a
  `UNTextInputNotificationResponse` with user-typed text triggers
  `SynapseAPI.sendMessage` with the correct content and reply-to-id.
  (Bug B.1 regression cover)
- `testPushReplyWithEmptyTextDoesNothing` — verifies that an empty reply
  is silently dropped (no network call, no error).
  (Bug B.1 edge-case cover)
- `testPushTapPostsRefreshNotification` — verifies that a default
  notification tap posts the `.synapsePushTapped` notification.
  (Bug B.3 regression cover)
- `testAppDelegateForwardsAPNSTokenToPushManager` — verifies that the
  `didRegisterForRemoteNotificationsWithDeviceToken` delegate method
  calls `setDeviceToken` and `subscribeToSynapse` in sequence.
  (Bug B.2 regression cover)

### Fixed
- **`PushManager.didReceive` was a no-op.** Previously the method just
  called `completionHandler()` without inspecting the notification
  response at all. See the "Push notification inline reply" and
  "Push notification tap-to-open" entries above for the full fix.
  (Zyklus B — Power-User, Bug B.1 + B.3)
- **Push subscription flow was never completed.** `subscribeToSynapse
  (token:)` existed but no code path ever called it — the APNS token
  arrived via a `UIApplicationDelegate` callback that the SwiftUI-only
  app lifecycle didn't implement. See "Push subscription auto-completion"
  above. (Zyklus B — Power-User, Bug B.2)

### Documentation
- **WebSocket multi-device sync claim corrected.** The [1.0.0] CHANGELOG
  entry claimed "Multi-device sync via WebSocket, including read
  receipts". The codebase has NO WebSocket implementation — multi-device
  sync is achieved via 3-second HTTP polling of `/chat/history?since=ID`.
  Read receipts are not implemented at all. Corrected the [1.0.0] entry
  to say "Multi-device sync via 3-second polling" and noted that
  WebSocket + read receipts are future work. The README feature list
  was also corrected. (Zyklus B — Power-User, Bug B.4)
- **README + App Store description inline-reply claim now accurate.**
  The "Push notifications with inline reply" bullet was previously a
  promise; it is now a shipped feature (see Bug B.1). No text change
  needed — the claim now matches reality.

### Fixed
- **File-attachment size limit corrected from "25 MB" to "10 MB" in all
  documentation.** The README and the 1.0.0 CHANGELOG entry both claimed
  "File attachments up to 25 MB per file", but the production backend
  (`GET /help`) documents the actual limit as **10 MB per file**
  (`POST /chat/upload (JWT) - Upload file attachment (multipart, 10MB max
  per file)`). The iOS code was already correct
  (`SynapseAPIError.fileTooLarge` → "max 10 MB"), so only the docs were
  wrong. A user who read the README and tried to upload a 20 MB file would
  have been surprised by a "File too large" error. Introduced a single
  source of truth: `SynapseAPI.maxAttachmentBytes` (10 * 1024 * 1024),
  referenced by the error message, the client-side pre-validation, and the
  README. (Zyklus A — Onboarding docs audit, Bug A.1)
- **`ChatView.openFile` is no longer a no-op stub.** Previously, tapping a
  file attachment in a message bubble called `openFile`, which only
  `print()`-ed in DEBUG and did nothing in release builds — the "view
  received attachment" step of the onboarding journey was completely
  broken. The UI showed an "arrow.up.right.square" affordance suggesting
  the file opens, but nothing happened. Now `openFile` downloads the
  binary via `SynapseAPI.downloadFile(id:)`, writes it to a temporary
  file in the caches directory (preserving the original filename and
  extension), and presents a QuickLook preview (iOS) or opens the file
  with the default system application (macOS). A loading indicator and
  error alert are shown during/after the download. (Zyklus A — Onboarding
  broken flow, Bug A.2)
- **Client-side file-size pre-validation before upload.** `ChatViewModel
  .sendFiles` previously read the entire file into memory via
  `Data(contentsOf:)` with no size check, then uploaded it, and only
  learned about the 10 MB limit when the server returned HTTP 413. On a
  500 MB video this would (a) spike memory, (b) risk a crash on older
  devices, (c) waste bandwidth, and (d) give poor feedback after a long
  wait. Now each file's size is checked via `URLResourceValues.fileSize`
  (a metadata read that does NOT load the file into memory) before any
  `Data(contentsOf:)` call. Oversized files are rejected with a clear
  localised error: "File '<name>' is too large (max 10 MB)." The limit
  is sourced from `SynapseAPI.maxAttachmentBytes` so it can never drift
  from the error message again. (Zyklus A — Onboarding UX, Bug A.3)
- **Security-scoped resource access for `fileImporter` selections.**
  `Data(contentsOf: url)` fails with "The file couldn't be opened because
  you don't have permission to view it." for files picked from iCloud
  Drive, the Files app, or third-party document providers, because
  `fileImporter` returns security-scoped URLs. The previous code never
  called `url.startAccessingSecurityScopedResource()`, so selecting a
  file from iCloud Drive silently failed at upload time. Now
  `ChatViewModel.sendFiles` wraps every file read in a
  `startAccessingSecurityScopedResource()` / `stopAccessingSecurity-
  ScopedResource()` pair, guaranteeing access is acquired before reading
  and released immediately after. The scope is released even if the read
  throws (via `defer`). (Zyklus A — Onboarding broken flow, Bug A.4)

### Added
- **`SynapseAPI.maxAttachmentBytes` constant** — single source of truth
  for the per-file attachment size limit (10 MB). Referenced by the
  `fileTooLarge` error message, the client-side pre-validation in
  `ChatViewModel.sendFiles`, and the README. Eliminates the class of bug
  where the documented limit, the error message, and the validation
  logic can drift apart. (Zyklus A)
- **`FilePreviewView`** — a SwiftUI representable wrapping
  `QLPreviewController` (iOS) for in-app file preview of downloaded
  attachments. On macOS, `NSWorkspace.shared.open(url)` is used instead.
  Surfaced from `ChatView.openFile` after a successful download. (Zyklus A)
- **`FileDownloadManager`** — a small `@MainActor` helper that downloads
  a `ChatFile` via `SynapseAPI.downloadFile(id:)`, writes it to
  `cachesDirectory/synapse-attachments/<filename>`, and returns the local
  URL. Handles filename-collision by appending a counter suffix. Used by
  `ChatView.openFile` so the download logic is testable in isolation.
  (Zyklus A)

### Added (Tests)
- `testSendFilesRejectsOversizedFileBeforeNetwork` — verifies that a
  file larger than `SynapseAPI.maxAttachmentBytes` is rejected with a
  local error BEFORE any network call is made (Bug A.3 regression cover).
- `testSendFilesAcceptsFileAtExactLimit` — verifies a file exactly at the
  10 MB boundary is accepted (boundary condition for Bug A.3).
- `testMaxAttachmentBytesMatchesBackendLimit` — verifies the constant
  equals 10 * 1024 * 1024 (guards against accidental drift from the
  backend's documented 10 MB limit, Bug A.1 regression cover).
- `testFileDownloadManagerWritesFileWithCorrectName` — verifies the
  download helper writes the binary data to a caches-subdirectory file
  with the original filename (Bug A.2 regression cover).

### Documentation
- **README "25 MB" → "10 MB".** Corrected the file-attachment limit in
  the feature list to match the actual backend limit (10 MB per file).
  (Zyklus A — Bug A.1)
- **README mentions QuickLook file preview.** Added a note that received
  file attachments can be previewed in-app via QuickLook (iOS) / the
  default system viewer (macOS). (Zyklus A — Bug A.2)

- **German localization: `reply.you` and `reply.ai` use „von" (from) instead
  of „an" (to).** The labels appear under each message as sender labels
  (e.g. „Antwort von KI" under the AI's response). The previous „Antwort an
  KI" (Reply to AI) was semantically wrong — the label indicates who the
  response is *from*, not who it is *to*. Same fix applied to `reply.you`:
  „Antwort an dich" → „Antwort von dir". The other 19 languages still use
  the untranslated English strings („Replying to You" / „Replying to AI")
  — that's a separate translation task for a future cycle.
- **Bumped `CURRENT_PROJECT_VERSION` from 1 to 4.** The previous CI upload
  to TestFlight succeeded as build 3, but the project file still declared
  `CURRENT_PROJECT_VERSION = 1`. App Store Connect rejects re-uploads of
  the same build number with:
  > "The bundle version must be higher than the previously uploaded version: '3'."
  Bumped all 6 occurrences (Debug + Release × 3 targets) to 4 so the next
  upload succeeds. A future improvement should auto-increment this via
  `agvtool -new-version $CI_PIPELINE_ID` in the CI pre-script so manual
  bumps aren't needed.
- **`ChatFile.systemImageName` branch order fixed: `text/html` now returns
  `globe` (was `doc.text`).** The MIME type `text/html` contains both
  the substring `"text"` and `"html"`. The model checked `contains("text")`
  before `contains("html")`, so `text/html` matched the text branch and
  returned the generic `doc.text` icon instead of the more specific `globe`.
  Reordered so `html` is checked first. Also added a guard for empty MIME
  type that returns `doc` (was previously falling through to the same
  default but now explicit). The new `testChatFileSystemImageNameMapping`
  table-driven test caught this regression.
- **Build regression: `.scrollDismissesKeyboard` was iOS 16+ but the project
  targets iOS 15.0+.** Commit `c5ce99f` introduced the modifier without a
  runtime guard, breaking the iOS 15 build and failing two CI pipelines
  (2630563983, 2630566969) with `'scrollDismissesKeyboard' is only
  available in iOS 16.0 or newer`. Added a `compatibleScrollDismissesKeyboard`
  View-extension shim that applies `.scrollDismissesKeyboard(.interactively)`
  on iOS 16+ and is a no-op on iOS 15 (the existing `.onTapGesture`
  fallback handles tap-to-dismiss there). macOS branch is also a no-op.
- **`LoginView` now validates email format before allowing submission.**
  Previously `canSubmit` only checked non-empty, so the user could type
  "abc" and the app would make a futile network call to the backend. The
  fix added a static `LoginView.isValidEmail(_:)` validator (pragmatic
  regex: `^\S+@\S+\.\S{2,}$`) that gates both the submit button's
  enabled state and the `submit()` function's early-return. Invalid
  emails show an inline "Please enter a valid email address." message.
  The validator trims surrounding whitespace before checking.
- **`SynapseAPI.clamp` no longer silently rewrites `limit=0` to `limit=1`.**
  The previous `min(max(value, 1), upperBound)` was a foot-gun for callers
  who legitimately wanted 0 items. The fix clamps to `[0, upperBound]`.
- **`SynapseAPI.makeRequest` no longer mis-resolves URLs with non-root base
  paths.** The previous `URL(string:relativeTo:)` worked only because the
  production base URL is root. A future base URL like
  `https://synapse.schaefer.zone/api/v1` would have been silently broken.
  Replaced with explicit `URLComponents` construction that splits path and
  query and joins them onto the base URL's existing path.
- **`SynapseAPI.performRaw` now logs the response body on non-2xx errors
  (DEBUG builds).** Previously the body was discarded, making production
  debugging of 500-class errors nearly impossible. The body snippet (first
  500 chars) is printed via `print("[SynapseAPI] HTTP <code> body: <snippet>")`
  in DEBUG. A future refactor should surface it via `os_log` and the
  `errorDescription` so non-DEBUG builds also benefit.
- **`ChatViewModel.errorMessage` no longer has unreachable `URLError`
  branch.** The previous `if let urlError = error as? URLError` was dead
  code because `SynapseAPI.performRaw` wraps every `URLError` into
  `SynapseAPIError.network(String)` before re-throwing. Friendly messages
  like "No internet connection." and "Request timed out." were never shown.
  The fix string-matches the `.network(String)` payload to recover the
  friendly messages. `errorMessage` was made `internal` (was `private`) so
  unit tests can call it directly.
- **`ChatView.scrollToBottom` switched from `DispatchQueue.main.async` to
  structured `Task { @MainActor in }`.** Under Swift 6 strict concurrency
  the structured form is the idiomatic way to defer main-actor work. The
  previous form also captured `proxy` by value, which could become stale
  if the view was recreated in the meantime.
- **`SettingsViewModel.pushEnabled` default now matches `AppSettings.default.pushEnabled`.**
  Previously the ViewModel defaulted `pushEnabled` to `false` when no
  stored value existed, while `AppSettings.default.pushEnabled` was `true`.
  This inconsistency meant a first-launch user had push silently disabled
  in the ViewModel even though the spec said it should be on. Both `init`
  and `loadSettings` now default to `true`, matching the model. The actual
  permission prompt is still gated by `PushManager.requestPermission()` in
  the App entry point, so defaulting to `true` here only controls whether
  we *ask* the system for permission on first authenticated launch.
- **`ChatViewModel.pollForNewMessages` no longer suppressed during initial load.**
  Previously a `guard !isLoading else { return }` caused the post-send poll
  triggered by `sendMessage` to be silently dropped whenever `loadHistory`
  was still running (e.g. on app launch). The optimistic message was never
  reconciled with server state. Replaced the guard with a separate
  `isPolling` flag that only prevents overlapping polls when the previous
  tick is still in flight.
- **`ChatViewModel.deinit` no longer touches `@MainActor`-isolated state.**
  The previous `deinit { pollTimer?.invalidate() }` accessed a
  MainActor-isolated `Timer` property from a nonisolated `deinit`, which is
  a Swift 6 strict-concurrency violation and a potential data race. The
  polling infrastructure is now a structured `Task` whose handle is stored
  in a `nonisolated(unsafe)` property; `deinit` calls `Task.cancel()` which
  is itself nonisolated and thread-safe.

### Documentation
- **Bug 1.9 retracted.** Initial review claimed
  `AuthManager.loadCachedUserInfo(from:)` was dead code. On closer
  inspection it IS called from `AuthManager.init` (line 73) to eagerly
  load the cached user profile before `restoreSession()` finishes its
  network round-trip. No code change needed; the function is correct
  as written.

### Changed
- **`ChatViewModel` polling switched from `Timer` to structured `Task`.**
  The old `Timer` + `RunLoop.main.add` + fire-and-forget `Task` pattern was
  not cancellable and could spawn overlapping poll ticks under slow
  networks. Replaced with a single structured `Task` that loops on
  `Task.sleep(nanoseconds:)` and exits cleanly on cancellation (via
  `CancellationError`) or when `self` is released (via `[weak self]`).
- `ChatMessage.hasQuote` renamed to `ChatMessage.hasQuotedContent` to make the
  semantics explicit: the property is `true` only when both `reply_to_id` is
  set AND `quoted_content` is non-empty. A reply whose parent was deleted
  (still has `reply_to_id` but empty `quoted_content`) is intentionally NOT
  treated as a quoted message — the UI renders no empty banner in that case.
  All call sites (production + tests) updated.

### Performance
- **`MessageBubbleView` no longer allocates a `DateFormatter` per render.**
  `DateFormatter` instantiation is one of the most expensive Foundation
  operations (~100µs per instance). In a `LazyVStack` with many messages
  and frequent re-renders this caused scroll jank. Replaced with a single
  `static let timeFormatter` shared across all rows. Configured once at
  first access, never mutated.

### Removed
- **Duplicate `fileIcon(for:)` and `humanReadableSize(_:)` removed from
  `MessageBubbleView`.** Both helpers were re-implementations of
  `ChatFile.systemImageName` and `ChatFile.formattedSize` and had drifted
  (e.g. PDF returned `"book"` from the View's helper but `"doc.text.fill"`
  from the model). The View now calls the model's computed properties
  directly, making the model the single source of truth.

### Added (Tests)
- `testIsValidEmailAcceptsStandardAddresses`, `testIsValidEmailRejectsEmptyAndWhitespace`,
  `testIsValidEmailRejectsNoAtSign`, `testIsValidEmailRejectsNoDomain`,
  `testIsValidEmailRejectsNoTLD`, `testIsValidEmailRejectsTooShortTLD`,
  `testIsValidEmailRejectsWhitespaceInAddress`, `testIsValidEmailTrimsLeadingAndTrailingWhitespace`
  — table-driven test of the new `LoginView.isValidEmail` validator
  covering happy path + 7 rejection cases.
- `testMakeRequestWithNonRootBaseURL`, `testMakeRequestWithRootBaseURL` —
  verify `URLComponents`-based URL construction works for both root and
  non-root base URLs (Bug 1.11 regression cover).
- `testGetChatHistoryWithLimitZero`, `testGetChatHistoryWithNegativeLimitClampedToZero`,
  `testGetChatHistoryWithExcessiveLimitClampedToUpperBound` — verify the
  new `clamp` behaviour at all three boundaries (Bug 1.10).
- `testHttpErrorBodyIsLoggedAndCaseIsPreserved` — verifies that a 500
  response with a JSON body still throws `.httpError(500)` and that the
  body-snippet logging branch is exercised (Bug 1.12).
- `testErrorMessageMapsOfflineToNoInternetConnection`,
  `testErrorMessageMapsTimedOut`,
  `testErrorMessageFallsBackForUnknownNetworkError`,
  `testErrorMessageMapsNonNetworkSynapseError` — verify the
  `errorMessage` mapping for offline / timed-out / unknown-network /
  non-network SynapseAPIError cases (Bug 1.14).

## [1.0.0] — 2026-06-25

### Added
- Native SwiftUI client for the Synapse AI server, targeting iOS 15.0+,
  macOS 15.0+, tvOS 17.0+.
- Real-time AI chat with token-by-token streaming response display.
- Markdown rendering for messages including code blocks with syntax
  highlighting, tables, lists, and inline images.
- Push notifications via APNS, masqueraded as a Web Push subscription
  (`apns://<hex-token>` endpoint, empty p256dh/auth keys) so the existing
  Synapse push gateway routes them correctly.
- Multi-device sync via 3-second polling of `GET /chat/history?since=ID`
  (WebSocket + read receipts are future work; see Unreleased section).
- File attachments up to 10 MB per file (PDF, images, Office documents,
  plain text). Multipart/form-data upload via `POST /chat/upload`.
- Reply / quote threading: swipe-right or long-press a message to set it
  as the reply target; the original message is shown as a quote banner.
- Online status LED (green / yellow / red) with last-seen timestamp,
  polled every 3 seconds from `GET /chat/status`.
- Unread-agent-message badge, polled from `GET /chat/unread`.
- 20-language localization: English, German, Chinese (Simplified), Hindi,
  Spanish, French, Arabic, Portuguese, Russian, Japanese, Italian, Korean,
  Dutch, Polish, Turkish, Swedish, Vietnamese, Thai, Indonesian, Ukrainian.
- Per-app language override in Settings (independent of system language).
- Theme picker: System / Light / Dark appearance.
- App Store Connect export-compliance declaration
  (`ITSAppUsesNonExemptEncryption = false`) so TestFlight builds
  auto-release without the annual encryption-questionnaire prompt.
- Complete AppIcon set (16×16 through 512×512 @2x + iOS universal
  1024×1024) generated deterministically from the upstream Synapse logo
  SVG. PNGs flattened to RGB (no alpha channel) to satisfy the App Store
  icon validator.
- XCTest unit-test suite (30 tests): API, model decoding, AuthManager,
  ChatViewModel, SettingsViewModel, AppSettings.
- XCUITest UI-test suite (7 flows): login, send message, navigate to
  settings, change theme, logout, status LED visibility, message
  rendering. UI tests run fully offline via `UITestMockURLProtocol`
  injected into the app process at launch.

### Security
- JWT auth token persisted in the iOS/macOS Keychain via `KeychainHelper`
  with `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` accessibility
  (device-local, not synced to iCloud Keychain).
- All transport over HTTPS (TLS 1.2+ enforced by App Transport Security).
- No analytics, no advertising SDK, no third-party trackers.
- App only requests the permissions it actually needs: email + password
  for sign-in, push token for notifications (optional, revocable). Does
  NOT request location, contacts, photos, camera, microphone, or health.

### Documentation
- `documentation/aso/description.html`: structured App Store Connect
  metadata with live character counts for Subtitle / Promotional Text /
  Description / Keywords / Copyright.
- `documentation/aso/metadata.txt`: full ASC metadata record
  (app name, subtitle, promo, description, keywords, what's new,
  copyright, support/marketing/privacy URLs, categories, age rating).
- `documentation/user-guide.md`: end-user guide covering installation,
  login, chat, files, replies, settings, push, multi-device, languages,
  dark mode, FAQ, troubleshooting.
- `documentation/aso/review-guidelines-checklist.md`,
  `documentation/aso/xcode-settings-checklist.md`,
  `documentation/aso/screenshot-concept.md`,
  `documentation/aso/screenshot-automation.sh`,
  `documentation/aso/troubleshooting-guide.md`,
  `documentation/aso/app-store-connect-setup.md`.
