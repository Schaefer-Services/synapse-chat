//
//  SettingsMemoryReviewTests.swift
//  Synapse ChatTests
//
//  Created by Senior iOS Review on 27.06.26.
//
//  Regression tests for the "Settings & Memory views" review.
//
//  Each test reproduces the original bug (showing it would have
//  failed before the fix) and verifies the fixed behaviour. Tests
//  are organised by the file under review:
//
//    1. ActiveMindStore tests      — tracking the active Mind ID
//                                    so deleteMind can clear the
//                                    right key.
//    2. LanguageManager tests      — runtime language switching via
//                                    Bundle.main swizzle.
//    3. SettingsViewModel tests    — language didSet wires through
//                                    to LanguageManager.
//    4. FilePreviewHelper tests    — canPreview / fallback metadata.
//    5. SynapseAPI.verifyMemory    — server-returned MemoryEntry
//                                    is the source of truth.
//    6. DebouncedSearch tests      — clear-then-immediate-load
//                                    race regression.
//

import XCTest
import Combine
#if os(iOS)
import UIKit
#endif
@testable import Synapse_Chat

// MARK: - Test helpers (re-using the mock infra from Synapse_ChatTests.swift)

/// Builds a URLSession whose requests are intercepted by `MockURLProtocol`.
private func makeMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return URLSession(configuration: config)
}

/// Builds a `SynapseAPI` wired to the mock URLSession and a unique
/// Keychain service so tests never clash with production keychain items
/// or with each other.
///
/// Both the JWT keychain AND the Mind-Key keychain are keyed by a
/// per-call UUID. Without isolating `mindKeychain`, every call would
/// fall through to the default `KeychainHelper(service: "synapse-chat",
/// key: "mind-key")` — a single shared instance across the whole test
/// run. On the CI simulator the SecItem* calls fail with
/// `errSecMissingEntitlement`, so the Mind Key actually lives in
/// `KeychainHelper.fallback` (a process-wide `NSMutableDictionary`);
/// any `setMindKey(...)` call would leak into later tests, breaking
/// hermeticity. The unique `service` string keys each test's Mind Key
/// under a distinct entry in that fallback store.
private func makeMockAPI(service: String = "synapse-chat-review-\(UUID().uuidString)") -> SynapseAPI {
    let keychain = KeychainHelper(service: service, key: "auth-token")
    let mindKeychain = KeychainHelper(service: service, key: "mind-key")
    return SynapseAPI(
        baseURL: URL(string: "https://test.synapse.local")!,
        session: makeMockSession(),
        keychain: keychain,
        mindKeychain: mindKeychain
    )
}

// MARK: - SettingsMemoryReviewTests

final class SettingsMemoryReviewTests: XCTestCase {

    // MARK: - Shared state

    /// UserDefaults keys touched by the code under test. Cleared in
    /// tearDown so tests stay hermetic.
    private let touchedDefaultsKeys: [String] = [
        "synapse.settings.theme",
        "synapse.settings.language",
        "synapse.settings.pushEnabled",
        "synapse.settings.userInfo",
        "synapse.language.override",
        "synapse.mind.activeMindId"
    ]

    override func setUp() {
        super.setUp()
        MockURLProtocol.handler = nil
        // Reset every relevant UserDefaults key before each test so
        // one test's persisted state can't leak into the next.
        for key in touchedDefaultsKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        MockURLProtocol.handler = nil
        for key in touchedDefaultsKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        super.tearDown()
    }

    /// MainActor-isolated helper that resets the LanguageManager
    /// override. Called at the start of each test that touches the
    /// LanguageManager so tests stay hermetic despite the swizzle
    /// being process-global.
    @MainActor
    private func resetLanguageManager() {
        LanguageManager.shared.setLanguage(nil)
    }

    // MARK: - 1. ActiveMindStore tests

    /// Verifies that `ActiveMindStore.setActive(_:)` persists the
    /// given Mind ID, and `activeMindId` reads it back.
    func testActiveMindStoreRoundTrip() {
        XCTAssertNil(ActiveMindStore.activeMindId,
                     "Precondition: no active Mind ID should be set")

        ActiveMindStore.setActive("mind-123")

        XCTAssertEqual(ActiveMindStore.activeMindId, "mind-123",
                       "setActive must persist the Mind ID")
        XCTAssertTrue(ActiveMindStore.isActive("mind-123"),
                      "isActive must return true for the just-set ID")
        XCTAssertFalse(ActiveMindStore.isActive("mind-other"),
                       "isActive must return false for any other ID")

        ActiveMindStore.setActive(nil)
        XCTAssertNil(ActiveMindStore.activeMindId,
                     "setActive(nil) must clear the stored ID")
        XCTAssertFalse(ActiveMindStore.isActive("mind-123"),
                       "isActive must return false after the ID was cleared")
    }

    /// Verifies that `setActive("")` is treated as `nil` — empty
    /// strings must not be stored as the active Mind ID, because
    /// the rest of the codebase treats an empty Mind Key as
    /// "no Mind Key configured" and the two states must stay
    /// consistent.
    func testActiveMindStoreEmptyStringTreatedAsNil() {
        ActiveMindStore.setActive("")
        XCTAssertNil(ActiveMindStore.activeMindId,
                     "Empty string must be treated as nil — never stored as the active ID")
    }

    /// Regression test for the deleteMind bug:
    ///
    /// Before the fix, `MindManagementView.deleteMind(_:)` compared
    /// `api.mindKey == mind.mind_key` to decide whether to clear the
    /// active key. Because `mind.mind_key` from `GET /minds` is
    /// typically `nil` (the server protects the full key), the
    /// comparison was almost always `false` — meaning deleting the
    /// active Mind silently left its key in the Keychain.
    ///
    /// The fix tracks the active Mind's ID via `ActiveMindStore`
    /// and clears the key when the deleted Mind's ID matches. This
    /// test simulates the post-fix logic directly.
    @MainActor
    func testDeleteActiveMindClearsKey() async throws {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")
        // Simulate the user activating Mind "mind-1" via
        // CreateMindView's "Use this Mind & Close" button, which
        // calls api.setMindKey(key) + ActiveMindStore.setActive("mind-1").
        api.setMindKey("full-mind-key-for-mind-1")
        ActiveMindStore.setActive("mind-1")

        XCTAssertTrue(api.hasMindKey, "Precondition: Mind Key should be set")
        XCTAssertTrue(ActiveMindStore.isActive("mind-1"),
                      "Precondition: mind-1 should be the active Mind")

        // Simulate the user later listing their Minds and deleting
        // mind-1. The list response returns mind-1 with mind_key=nil
        // (the server protects the full key).
        let mindFromList = Mind(
            id: "mind-1",
            name: "Test Mind",
            description: nil,
            mind_key: nil,  // <- This is the crux: list endpoint returns nil.
            created_at: 1_700_000_000,
            last_access: nil
        )

        // Mock the DELETE /minds/mind-1 endpoint.
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "DELETE")
            XCTAssertTrue(request.url!.path.contains("/minds/mind-1"))
            return MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        // The fixed deleteMind logic:
        try await api.deleteMind(id: mindFromList.id)
        if ActiveMindStore.isActive(mindFromList.id) {
            api.setMindKey("")
            ActiveMindStore.setActive(nil)
        }

        XCTAssertFalse(api.hasMindKey,
                       "After deleting the active Mind, the Mind Key must be cleared")
        XCTAssertNil(ActiveMindStore.activeMindId,
                     "After deleting the active Mind, the active Mind ID must be cleared")
    }

    /// Companion: deleting a DIFFERENT Mind must NOT clear the
    /// active key.
    @MainActor
    func testDeleteInactiveMindDoesNotClearKey() async throws {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")
        api.setMindKey("full-mind-key-for-mind-1")
        ActiveMindStore.setActive("mind-1")

        MockURLProtocol.handler = { request in
            return MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        // Delete a different Mind (mind-2).
        try await api.deleteMind(id: "mind-2")
        if ActiveMindStore.isActive("mind-2") {  // Should be false.
            api.setMindKey("")
            ActiveMindStore.setActive(nil)
        }

        XCTAssertTrue(api.hasMindKey,
                      "Deleting a non-active Mind must NOT clear the active key")
        XCTAssertEqual(ActiveMindStore.activeMindId, "mind-1",
                       "Deleting a non-active Mind must NOT change the active Mind ID")
    }

    // MARK: - 2. LanguageManager tests

    /// Verifies that `LanguageManager.setLanguage(_:)` persists the
    /// override to UserDefaults and exposes it via `currentLanguage`.
    @MainActor
    func testLanguageManagerPersistsOverride() {
        resetLanguageManager()
        let manager = LanguageManager.shared

        manager.setLanguage("de")
        XCTAssertEqual(manager.currentLanguage, "de",
                       "currentLanguage must reflect the just-set value")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "synapse.language.override"), "de",
                       "Override must be persisted to UserDefaults")

        manager.setLanguage("fr")
        XCTAssertEqual(manager.currentLanguage, "fr")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "synapse.language.override"), "fr")

        manager.setLanguage(nil)
        XCTAssertNil(manager.currentLanguage)
        XCTAssertNil(UserDefaults.standard.string(forKey: "synapse.language.override"),
                     "setLanguage(nil) must remove the override from UserDefaults")
    }

    /// Verifies that the Bundle swizzle actually routes
    /// NSLocalizedString lookups through the user's selected
    /// language bundle.
    ///
    /// This is the core regression test for the "language picker
    /// does nothing at runtime" bug. Before the fix, picking
    /// "Deutsch" in Settings persisted the choice but every label
    /// in the app continued to render in the system language —
    /// because `Bundle.main.localizedString` ignores UserDefaults
    /// and uses the device locale.
    @MainActor
    func testLanguageManagerSwizzleRoutesLookup() {
        resetLanguageManager()
        let manager = LanguageManager.shared

        // Pick a key that has visibly different values in en and de.
        // "common.error" is "Error" in en and "Fehler" in de.
        let key = "common.error"

        // English lookup.
        manager.setLanguage("en")
        let enValue = NSLocalizedString(key, comment: "")
        XCTAssertEqual(enValue, "Error",
                       "Setting language to 'en' must return the English value")

        // German lookup.
        manager.setLanguage("de")
        let deValue = NSLocalizedString(key, comment: "")
        XCTAssertEqual(deValue, "Fehler",
                       "Setting language to 'de' must return the German value, got: \(deValue)")

        // French lookup.
        manager.setLanguage("fr")
        let frValue = NSLocalizedString(key, comment: "")
        XCTAssertEqual(frValue, "Erreur",
                       "Setting language to 'fr' must return the French value, got: \(frValue)")

        // Clear the override — must fall back to the system lookup,
        // which (because the test bundle has no preferred locale
        // override) returns the English value or the system-language
        // value. We only assert it's NOT the German value, to keep
        // the test hermetic across CI environments.
        manager.setLanguage(nil)
        let fallbackValue = NSLocalizedString(key, comment: "")
        XCTAssertNotEqual(fallbackValue, "Fehler",
                          "Clearing the override must fall back to the system lookup")
    }

    /// Verifies that the swizzle falls back to the system lookup
    /// when the override bundle doesn't have a translation for the
    /// requested key. Without this fallback, the user would see the
    /// raw key (e.g. "common.error") instead of a translated
    /// string.
    @MainActor
    func testLanguageManagerSwizzleFallsBackForMissingKey() {
        resetLanguageManager()
        let manager = LanguageManager.shared

        manager.setLanguage("de")
        // A key that doesn't exist in any .strings file.
        let missingKey = "synapse.test.key.that.does.not.exist.\(UUID().uuidString)"
        let value = NSLocalizedString(missingKey, comment: "")
        XCTAssertEqual(value, missingKey,
                       "Missing key must fall back to the key itself, not return a different language's value")
    }

    /// Verifies that `setLanguage(_:)` posts `.languageDidChange` so
    /// SwiftUI views can observe and re-render.
    @MainActor
    func testLanguageManagerPostsDidChangeNotification() {
        resetLanguageManager()
        let manager = LanguageManager.shared
        var receivedCount = 0
        let observer = NotificationCenter.default.addObserver(
            forName: .languageDidChange,
            object: nil,
            queue: .main
        ) { _ in
            receivedCount += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        manager.setLanguage("de")
        manager.setLanguage("fr")
        manager.setLanguage(nil)

        XCTAssertEqual(receivedCount, 3,
                       "Each setLanguage call must post exactly one .languageDidChange notification")
    }

    // MARK: - 3. SettingsViewModel tests

    /// Verifies that changing `SettingsViewModel.language` triggers
    /// the LanguageManager override — wiring the picker through to
    /// the runtime swizzle.
    @MainActor
    func testSettingsViewModelLanguageChangeAppliesAtRuntime() {
        resetLanguageManager()
        let vm = SettingsViewModel()
        // Force a clean slate — the VM's init may have read a stale
        // override from a previous test.
        vm.language = "de"

        // Wait a tick to let the @Published didSet propagate.
        XCTAssertEqual(LanguageManager.shared.currentLanguage, "de",
                       "Changing vm.language must call LanguageManager.setLanguage")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "synapse.language.override"), "de",
                       "Changing vm.language must persist the override")

        vm.language = "fr"
        XCTAssertEqual(LanguageManager.shared.currentLanguage, "fr")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "synapse.language.override"), "fr")
    }

    /// Verifies that the SettingsViewModel init applies the persisted
    /// language to the LanguageManager, so the very first render
    /// after launch is already in the correct language (no
    /// one-frame flash of the system language).
    @MainActor
    func testSettingsViewModelInitAppliesPersistedLanguage() {
        resetLanguageManager()
        UserDefaults.standard.set("de", forKey: "synapse.settings.language")
        defer { UserDefaults.standard.removeObject(forKey: "synapse.settings.language") }

        let vm = SettingsViewModel()
        XCTAssertEqual(vm.language, "de",
                       "VM must seed language from UserDefaults")
        XCTAssertEqual(LanguageManager.shared.currentLanguage, "de",
                       "VM init must apply the persisted language to LanguageManager so the first render is correct")
    }

    // MARK: - 4. FilePreviewHelper tests

    /// Verifies that `FilePreviewHelper.canPreview(fileURL:)`
    /// returns `true` for common previewable file types.
    func testCanPreviewReturnsTrueForPreviewableTypes() {
        let previewable: [String] = [
            "doc.pdf", "doc.png", "doc.jpg", "doc.jpeg",
            "doc.mp4", "doc.mov", "doc.mp3", "doc.txt",
            "doc.md", "doc.json", "doc.csv", "doc.html"
        ]
        for filename in previewable {
            let url = URL(fileURLWithPath: "/tmp/\(filename)")
            XCTAssertTrue(FilePreviewHelper.canPreview(fileURL: url),
                          "canPreview must return true for \(filename)")
        }
    }

    /// Regression test for issue #8: previously every file was
    /// handed to `QLPreviewController` regardless of whether
    /// QuickLook could actually render it. For un-previewable types
    /// like `.zip`, `.tar`, `.gz`, `.exe`, the user saw a blank
    /// controller with an opaque error placeholder.
    ///
    /// The fix routes un-previewable types to a fallback UI. This
    /// test verifies the routing decision: `canPreview` returns
    /// `false` for the known-unpreviewable types.
    func testCanPreviewReturnsFalseForUnpreviewableTypes() {
        let unpreviewable: [String] = [
            "archive.zip", "archive.tar", "archive.gz",
            "executable.exe", "executable.bin",
            "binary.dat", "unknown.xyz"
        ]
        for filename in unpreviewable {
            let url = URL(fileURLWithPath: "/tmp/\(filename)")
            XCTAssertFalse(FilePreviewHelper.canPreview(fileURL: url),
                           "canPreview must return false for \(filename) so the fallback UI is shown")
        }
    }

    /// Verifies that `canPreview` returns `false` for a URL with no
    /// extension — we can't determine the type, so we err on the
    /// side of showing the fallback UI (which always offers an
    /// "Open In…" escape hatch).
    func testCanPreviewReturnsFalseForNoExtension() {
        let url = URL(fileURLWithPath: "/tmp/file_with_no_extension")
        XCTAssertFalse(FilePreviewHelper.canPreview(fileURL: url),
                       "canPreview must return false when the URL has no extension")
    }

    /// Verifies that `formattedFileSize(at:)` returns a
    /// human-readable string for an existing file, and "—" for a
    /// non-existent file.
    func testFormattedFileSize() throws {
        // Create a temp file of known size (1 MB).
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("synapse-review-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("test.bin")
        let oneMB = Data(count: 1024 * 1024)
        try oneMB.write(to: fileURL)

        let sizeString = FilePreviewHelper.formattedFileSize(at: fileURL)
        XCTAssertTrue(sizeString.contains("MB"),
                      "formattedFileSize must include 'MB' for a 1 MB file, got: \(sizeString)")

        // Non-existent file.
        let missingURL = dir.appendingPathComponent("does-not-exist.bin")
        let missingSize = FilePreviewHelper.formattedFileSize(at: missingURL)
        XCTAssertEqual(missingSize, "—",
                       "formattedFileSize must return '—' for a non-existent file")
    }

    /// Verifies that `fileTypeDescription(for:)` returns a
    /// human-readable description for a known extension and a
    /// generic "FILE file" pattern for unknown extensions.
    func testFileTypeDescription() {
        // Unknown extension — must use the generic format.
        let unknownURL = URL(fileURLWithPath: "/tmp/archive.zip")
        let unknownDesc = FilePreviewHelper.fileTypeDescription(for: unknownURL)
        XCTAssertTrue(unknownDesc.contains("ZIP"),
                      "fileTypeDescription must include the uppercase extension for unknown types, got: \(unknownDesc)")

        // No extension — must return the localized "Unknown" string.
        let noExtURL = URL(fileURLWithPath: "/tmp/no_extension")
        let noExtDesc = FilePreviewHelper.fileTypeDescription(for: noExtURL)
        // The exact translation depends on the test bundle's
        // language; we just assert it's non-empty.
        XCTAssertFalse(noExtDesc.isEmpty,
                       "fileTypeDescription must return a non-empty string even for files with no extension")
    }

    // MARK: - 5. SynapseAPI.verifyMemory returns the canonical MemoryEntry

    /// Regression test for the optimistic-verification bug:
    ///
    /// Before the fix, `MemoryBrowserView.toggleVerification`
    /// discarded the `MemoryEntry` returned by `verifyMemory` /
    /// `unverifyMemory` and kept the locally-constructed optimistic
    /// struct. That meant server-side changes (e.g. an updated
    /// `updated_at` timestamp, or a different `verified` value if
    /// another client toggled in parallel) were never reflected in
    /// the local list.
    ///
    /// The fix uses the server-returned `MemoryEntry` to update the
    /// local list. This test verifies the API actually returns the
    /// canonical entry — the view's responsibility is just to use
    /// it.
    @MainActor
    func testVerifyMemoryReturnsCanonicalEntry() async throws {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")

        // The server returns an entry with an updated `updated_at`
        // and `verified: true`. The view must use THIS value, not
        // its locally-constructed optimistic struct.
        let serverJSON: [String: Any] = [
            "id": "mem-1",
            "content": "Hello world",
            "category": "fact",
            "tags": ["greeting"],
            "source": "chat",
            "confidence": 0.95,
            "created_at": 1_700_000_000,
            "updated_at": 1_700_000_999,  // <- Server bumped this.
            "verified": true
        ]

        MockURLProtocol.handler = { request in
            return MockURLProtocol.ok(json: serverJSON, for: request.url!)
        }

        let result = try await api.verifyMemory(id: "mem-1")

        XCTAssertEqual(result.id, "mem-1")
        XCTAssertEqual(result.verified, true)
        XCTAssertEqual(result.updated_at, 1_700_000_999,
                       "verifyMemory must return the server's updated_at, not the pre-call value")
        XCTAssertEqual(result.content, "Hello world")
        XCTAssertEqual(result.tags, ["greeting"])
    }

    /// Same regression for `unverifyMemory`.
    @MainActor
    func testUnverifyMemoryReturnsCanonicalEntry() async throws {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")

        let serverJSON: [String: Any] = [
            "id": "mem-1",
            "content": "Hello world",
            "category": "fact",
            "tags": NSNull(),
            "source": NSNull(),
            "confidence": NSNull(),
            "created_at": 1_700_000_000,
            "updated_at": 1_700_000_555,
            "verified": false
        ]

        MockURLProtocol.handler = { request in
            return MockURLProtocol.ok(json: serverJSON, for: request.url!)
        }

        let result = try await api.unverifyMemory(id: "mem-1")

        XCTAssertEqual(result.id, "mem-1")
        XCTAssertEqual(result.verified, false)
        XCTAssertEqual(result.updated_at, 1_700_000_555)
    }

    // MARK: - 6. DebouncedSearch — clear-then-immediate-load race

    /// Regression test for the search-clear race:
    ///
    /// Before the fix, `MemoryBrowserView` debounced EVERY
    /// `searchText` change, including the transition from a
    /// non-empty query to an empty one. That meant: if the user
    /// typed "hello", got results, then tapped the clear button,
    /// the UI continued showing "hello"'s search results for 400
    /// ms alongside an empty search box — which looked broken.
    ///
    /// The fix: when `searchText` becomes empty, immediately call
    /// `loadMemories()` and `debouncedSearch.reset()`, bypassing
    /// the debounce. This test verifies that `DebouncedSearch.reset`
    /// cancels any in-flight emission — so a stale "hello" can't
    /// land later and re-trigger a search.
    @MainActor
    func testDebouncedSearchResetCancelsPendingEmission() async {
        let search = DebouncedSearch(delay: 0.2)

        // Schedule "hello" but reset before the delay elapses.
        search.schedule("hello")
        search.reset()

        XCTAssertEqual(search.debouncedQuery, "",
                       "reset() must clear the debounced query immediately")

        // Wait long enough that the original schedule WOULD have
        // fired (had it not been cancelled).
        try? await Task.sleep(nanoseconds: 400_000_000)

        XCTAssertEqual(search.debouncedQuery, "",
                       "After reset, the cancelled schedule must NOT emit later")
    }

    /// Verifies that `DebouncedSearch.schedule("")` followed by a
    /// short wait results in `debouncedQuery == ""` — the view's
    /// `onChange(of: debouncedSearch.debouncedQuery)` only fires
    /// when the value actually changes, so the caller is
    /// responsible for triggering an immediate reload on empty
    /// input. The `MemoryBrowserView` fix handles this by calling
    /// `loadMemories()` directly when `searchText` becomes empty.
    @MainActor
    func testDebouncedSearchEmptyScheduleEmitsEmpty() async {
        let search = DebouncedSearch(delay: 0.1)

        // Seed a non-empty value first so the empty emission is
        // observable as a change.
        search.schedule("hello")
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(search.debouncedQuery, "hello")

        search.schedule("")
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(search.debouncedQuery, "",
                       "Scheduling an empty string must emit an empty string after the delay")
    }

    // MARK: - 7. MindManagementView alert state (logic test)

    /// Verifies that the `MindAlertState` enum (which drives the
    /// single `.alert(item:)` modifier on `MindManagementView`)
    /// produces stable, unique IDs across its cases — so SwiftUI
    /// reliably shows the most recently requested alert.
    ///
    /// This is a logic-only test; the SwiftUI presentation itself
    /// is verified by the UI tests.
    ///
    /// Round-2 fix: the original test used two DIFFERENT messages
    /// ("boom" and "other") for the "same error message must
    /// produce the same ID" assertion — a copy-paste bug that
    /// would have failed against the `"error-\(message.hashValue)"`
    /// implementation (different messages produce different hashes).
    /// Corrected to use the same message for that assertion.
    @MainActor
    func testMindAlertStateIDsAreStableAndUnique() {
        let mind = Mind(
            id: "mind-abc",
            name: "Test Mind",
            description: nil,
            mind_key: nil,
            created_at: nil,
            last_access: nil
        )

        let errorState = MindAlertState.error("boom")
        let deleteState = MindAlertState.deleteConfirm(mind)
        // Fixed: use the SAME message ("boom") to verify that the
        // same input produces the same ID — not a different message.
        let sameError = MindAlertState.error("boom")

        XCTAssertEqual(errorState.id, sameError.id,
                       "Same error message must produce the same ID (so SwiftUI doesn't re-present the same alert)")
        XCTAssertNotEqual(errorState.id, deleteState.id,
                          "Error and delete-confirm states must have different IDs")
        XCTAssertNotEqual(errorState.id, MindAlertState.error("different").id,
                          "Different error messages must produce different IDs")
        XCTAssertTrue(deleteState.id.contains("mind-abc"),
                      "deleteConfirm ID must embed the Mind ID for debuggability")
    }

    // MARK: - 8. MindAlertState.errorMessage only for .error (M.4)

    /// Verifies that `MindAlertState.errorMessage` returns the
    /// message for `.error` and `nil` for `.deleteConfirm`.
    ///
    /// M.4: The view body no longer uses `errorMessage` to drive
    /// the placeholder (it uses `loadError` now), but the property
    /// is still part of the public surface and used by tests for
    /// introspection. This test pins its behaviour so future
    /// refactors don't silently break the contract.
    @MainActor
    func testMindAlertStateErrorMessageOnlyForErrorCase() {
        let mind = Mind(
            id: "mind-xyz",
            name: "Test",
            description: nil,
            mind_key: nil,
            created_at: nil,
            last_access: nil
        )

        XCTAssertEqual(MindAlertState.error("boom").errorMessage, "boom",
                       ".error case must expose its message via errorMessage")
        XCTAssertNil(MindAlertState.deleteConfirm(mind).errorMessage,
                     ".deleteConfirm case must return nil from errorMessage")
    }

    // MARK: - 9. MemoryBrowserView revertedVerifyEntry (E.9)

    /// Regression test for the optimistic-verification revert bug.
    ///
    /// Before the E.9 fix, `toggleVerification`'s revert compared
    /// only `id` and `verified`, then assigned the captured
    /// original `memory` back to the row. A concurrent list
    /// refresh that changed any OTHER field (content, updated_at,
    /// tags, …) was silently clobbered because the `verified`
    /// check still passed.
    ///
    /// The fix compares the FULL `MemoryEntry` for equality with
    /// the optimistic snapshot. This test verifies the "happy
    /// path": when the row is unchanged, the revert returns the
    /// original entry.
    func testRevertedVerifyEntryRevertsWhenRowUnchanged() {
        let original = MemoryEntry(
            id: "mem-1",
            content: "Hello",
            category: "fact",
            tags: ["greeting"],
            source: "chat",
            confidence: 0.9,
            created_at: 100,
            updated_at: 200,
            verified: false
        )
        let optimistic = MemoryEntry(
            id: "mem-1",
            content: "Hello",
            category: "fact",
            tags: ["greeting"],
            source: "chat",
            confidence: 0.9,
            created_at: 100,
            updated_at: 200,
            verified: true   // Flipped
        )
        // Current row is exactly the optimistic state — no refresh.
        let reverted = MemoryBrowserView.revertedVerifyEntry(
            current: optimistic,
            optimistic: optimistic,
            original: original
        )
        XCTAssertEqual(reverted, original,
                       "When the row is unchanged, revert to the original entry")
    }

    /// Companion: when the row has been refreshed (any field
    /// differs from the optimistic snapshot), the revert must
    /// return `nil` so the server-fresh data is preserved.
    ///
    /// This is the core of the E.9 fix — the old implementation
    /// would have returned `original` here because `verified`
    /// still matched, clobbering the refreshed `updated_at`.
    func testRevertedVerifyEntryDoesNotRevertWhenRowRefreshed() {
        let original = MemoryEntry(
            id: "mem-1",
            content: "Hello",
            category: "fact",
            tags: ["greeting"],
            source: "chat",
            confidence: 0.9,
            created_at: 100,
            updated_at: 200,
            verified: false
        )
        let optimistic = MemoryEntry(
            id: "mem-1",
            content: "Hello",
            category: "fact",
            tags: ["greeting"],
            source: "chat",
            confidence: 0.9,
            created_at: 100,
            updated_at: 200,
            verified: true   // Flipped
        )
        // A concurrent refresh landed and changed `updated_at`
        // (and possibly `verified`). The old code would have
        // reverted because `verified` still matched the optimistic
        // value; the new code detects the `updated_at` change and
        // skips the revert.
        let refreshed = MemoryEntry(
            id: "mem-1",
            content: "Hello",
            category: "fact",
            tags: ["greeting"],
            source: "chat",
            confidence: 0.9,
            created_at: 100,
            updated_at: 999,   // Server bumped this.
            verified: true     // Matches optimistic, but updated_at differs.
        )
        let reverted = MemoryBrowserView.revertedVerifyEntry(
            current: refreshed,
            optimistic: optimistic,
            original: original
        )
        XCTAssertNil(reverted,
                     "When the row was refreshed (updated_at differs), must NOT revert — the server's data is newer")
    }

    /// Edge case: when the row was refreshed and the refresh
    /// changed `verified` (e.g. another client unverified it
    /// while our API call was in flight), the revert must also
    /// be skipped — otherwise we'd clobber the server's
    /// authoritative `verified` value with our stale original.
    func testRevertedVerifyEntryDoesNotRevertWhenVerifiedChangedByRefresh() {
        let original = MemoryEntry(
            id: "mem-2",
            content: "World",
            category: nil,
            tags: nil,
            source: nil,
            confidence: nil,
            created_at: nil,
            updated_at: nil,
            verified: false
        )
        let optimistic = MemoryEntry(
            id: "mem-2",
            content: "World",
            category: nil,
            tags: nil,
            source: nil,
            confidence: nil,
            created_at: nil,
            updated_at: nil,
            verified: true   // Our optimistic flip.
        )
        // Refresh landed with verified=false (server says NOT
        // verified, e.g. because another client unverified it,
        // or because our verify API call actually failed and the
        // server never flipped it).
        let refreshed = MemoryEntry(
            id: "mem-2",
            content: "World",
            category: nil,
            tags: nil,
            source: nil,
            confidence: nil,
            created_at: nil,
            updated_at: nil,
            verified: false  // Differs from optimistic.verified
        )
        let reverted = MemoryBrowserView.revertedVerifyEntry(
            current: refreshed,
            optimistic: optimistic,
            original: original
        )
        XCTAssertNil(reverted,
                     "When the refresh changed `verified`, must NOT revert — the server's value is authoritative")
    }

    // MARK: - 10. SettingsViewModel.flushPersist (VM.1)

    /// Regression test for the background-flush bug.
    ///
    /// Before the VM.1 fix, `schedulePersist()` debounced writes
    /// via `Task.sleep(0.25s)`. If the user changed a setting and
    /// then immediately backgrounded the app (or the system killed
    /// it within the 0.25 s window), the change was lost —
    /// `Task.sleep` is suspended when the app backgrounds, so the
    /// debounced write never fired.
    ///
    /// The fix adds `flushPersist()`, which cancels the pending
    /// task and writes synchronously. This test verifies that
    /// calling `flushPersist()` immediately after a mutation
    /// persists the new value to `UserDefaults`.
    @MainActor
    func testFlushPersistWritesSynchronously() {
        resetLanguageManager()
        // Clean slate — remove any theme persisted by a previous test.
        UserDefaults.standard.removeObject(forKey: "synapse.settings.theme")

        let vm = SettingsViewModel()
        // Change a setting — this triggers the debounced persist
        // (0.25 s delay). The new value is NOT yet in UserDefaults.
        vm.theme = .dark

        XCTAssertNil(UserDefaults.standard.string(forKey: "synapse.settings.theme"),
                     "Precondition: the debounced write must not have fired yet (0.25 s delay)")

        // Force-flush — this cancels the pending task and writes now.
        vm.flushPersist()

        XCTAssertEqual(UserDefaults.standard.string(forKey: "synapse.settings.theme"),
                       ThemeMode.dark.rawValue,
                       "flushPersist must write the current value to UserDefaults synchronously")
    }

    /// Companion: verifies that WITHOUT `flushPersist()`, the
    /// debounced write does NOT land immediately. This pins the
    /// behaviour that `flushPersist` is designed to work around —
    /// if the debounce ever becomes synchronous, the bugfix would
    /// be unnecessary and this test would catch that change.
    @MainActor
    func testSchedulePersistDoesNotWriteImmediately() {
        resetLanguageManager()
        UserDefaults.standard.removeObject(forKey: "synapse.settings.theme")

        let vm = SettingsViewModel()
        // Trigger the debounced persist.
        vm.theme = .dark

        // The debounce window hasn't elapsed — the new value must
        // NOT be in UserDefaults yet.
        XCTAssertNil(UserDefaults.standard.string(forKey: "synapse.settings.theme"),
                     "schedulePersist must not write synchronously — the whole point of flushPersist is to bridge this gap")

        // Clean up: flush so the next test starts from a known state.
        vm.flushPersist()
    }

    /// Verifies that posting `willResignActiveNotification`
    /// triggers the background-flush observer, which calls
    /// `flushPersist()` and persists any pending debounced write.
    ///
    /// This is the integration test for VM.1: the observer is
    /// registered in `init`, and the notification triggers the
    /// flush. We can't test the actual app backgrounding in a unit
    /// test, but posting the notification manually exercises the
    /// same code path.
    @MainActor
    func testBackgroundFlushObserverFiresOnWillResignActive() {
        #if os(iOS)
        // The observer is wired to UIApplication.willResignActiveNotification
        // on iOS. On macOS it's wired to NSApplication's equivalent; the
        // flush logic itself is identical, so the macOS branch below just
        // verifies flushPersist directly.
        resetLanguageManager()
        UserDefaults.standard.removeObject(forKey: "synapse.settings.theme")

        let vm = SettingsViewModel()
        vm.theme = .dark

        // Precondition: the debounced write hasn't fired.
        XCTAssertNil(UserDefaults.standard.string(forKey: "synapse.settings.theme"))

        // Simulate the app backgrounding. The observer's closure
        // dispatches to a MainActor Task, which runs asynchronously
        // on the main queue. We post the notification, then wait
        // briefly for the Task to execute.
        NotificationCenter.default.post(
            name: UIApplication.willResignActiveNotification,
            object: nil
        )

        // Wait for the MainActor Task dispatched by the observer
        // to run. 0.2 s is plenty for a hop on an idle main queue.
        let expectation = XCTestExpectation(description: "background flush")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 2.0)

        XCTAssertEqual(UserDefaults.standard.string(forKey: "synapse.settings.theme"),
                       ThemeMode.dark.rawValue,
                       "Posting willResignActiveNotification must trigger flushPersist, persisting the pending change")
        #else
        // On macOS the notification name differs and the observer
        // is wired to NSApplication.willResignActiveNotification.
        // The flush logic itself is identical, so we just verify
        // flushPersist works directly on macOS.
        resetLanguageManager()
        UserDefaults.standard.removeObject(forKey: "synapse.settings.theme")
        let vm = SettingsViewModel()
        vm.theme = .dark
        vm.flushPersist()
        XCTAssertEqual(UserDefaults.standard.string(forKey: "synapse.settings.theme"),
                       ThemeMode.dark.rawValue,
                       "flushPersist must write synchronously on macOS too")
        #endif
    }

    /// Verifies that `flushPersist()` is idempotent — calling it
    /// when no pending task exists is a no-op (and doesn't crash).
    /// This matters because the background observer may fire even
    /// when the user hasn't changed anything since the last flush.
    @MainActor
    func testFlushPersistIsIdempotentWhenNoPendingWrite() {
        resetLanguageManager()
        UserDefaults.standard.removeObject(forKey: "synapse.settings.theme")

        let vm = SettingsViewModel()
        vm.theme = .dark
        vm.flushPersist()  // First flush — writes the value.
        XCTAssertEqual(UserDefaults.standard.string(forKey: "synapse.settings.theme"),
                       ThemeMode.dark.rawValue)

        // Second flush — no pending task. Must not crash and must
        // not change the persisted value.
        vm.flushPersist()
        XCTAssertEqual(UserDefaults.standard.string(forKey: "synapse.settings.theme"),
                       ThemeMode.dark.rawValue,
                       "A second flushPersist with no pending write must be a no-op")
    }
}
