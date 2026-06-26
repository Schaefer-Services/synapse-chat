# Changelog

All notable changes to **Synapse Chat** (iOS / macOS app) are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Categories used: `Added`, `Changed`, `Fixed`, `Removed`, `Security`, `Performance`, `Documentation`.

## [Unreleased]

### Fixed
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
- Multi-device sync via WebSocket, including read receipts so notifications
  only fire on devices that haven't yet seen the reply.
- File attachments up to 25 MB per file (PDF, images, Office documents,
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
