# Changelog

All notable changes to **Synapse Chat** (iOS / macOS app) are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Categories used: `Added`, `Changed`, `Fixed`, `Removed`, `Security`, `Performance`, `Documentation`.

## [Unreleased]

### Fixed
- **Build regression: `.scrollDismissesKeyboard` was iOS 16+ but the project
  targets iOS 15.0+.** Commit `c5ce99f` introduced the modifier without a
  runtime guard, breaking the iOS 15 build and failing two CI pipelines
  (2630563983, 2630566969) with `'scrollDismissesKeyboard' is only
  available in iOS 16.0 or newer`. Added a `compatibleScrollDismissesKeyboard`
  View-extension shim that applies `.scrollDismissesKeyboard(.interactively)`
  on iOS 16+ and is a no-op on iOS 15 (the existing `.onTapGesture`
  fallback handles tap-to-dismiss there). macOS branch is also a no-op.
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
- `testChatFileFormattedSizeBytes`, `testChatFileFormattedSizeKilobytes`,
  `testChatFileFormattedSizeMegabytes`,
  `testChatFileFormattedSizeBoundaryBetweenBAndKB` — lock in size-formatting
  edge cases (1023 B / 1024 B boundary, MB threshold).
- `testChatFileSystemImageNameMapping` — table-driven test covering every
  MIME-type branch of `ChatFile.systemImageName`.
- `testChatFileSystemImageNameFallback` — unknown MIME falls back to `"doc"`.
- `testChatFileExtensionExtraction` — extension is lowercased, no leading dot.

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
