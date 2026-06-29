//
//  ModelsHelpersReviewV2Tests.swift
//  Synapse ChatTests
//
//  Created by Models & Helpers v2 Review on 30.06.26.
//
//  Regression tests for the "Models & Helpers v2" review of:
//    - Synapse Chat/Models/AppSettings.swift
//    - Synapse Chat/Models/ChatMessage.swift
//    - Synapse Chat/Models/MemoryEntry.swift
//    - Synapse Chat/Models/Mind.swift
//    - Synapse Chat/Models/UserInfo.swift
//    - Synapse Chat/Models/ChatFile.swift
//    - Synapse Chat/Models/MemoryStats.swift
//    - Synapse Chat/Models/ChatStatus.swift
//    - Synapse Chat/Helpers/PlatformColors.swift
//    - Synapse Chat/Helpers/DebouncedSearch.swift
//    - Synapse Chat/Helpers/LanguageCatalog.swift
//    - Synapse Chat/Helpers/LanguageManager.swift
//
//  Each test reproduces the original bug (showing it would have
//  failed before the fix) and verifies the fixed behaviour. Tests
//  are organised by the fix they cover:
//
//    Fix 1 (MemoryEntry, HIGH):     `confidenceLabel` NaN / ±Infinity
//                                   crash + out-of-range clamping.
//    Fix 2 (DebouncedSearch, HIGH): `init(delay:)` NaN / ±Infinity
//                                   crash (the previous `max(0, delay)`
//                                   clamp let NaN through because
//                                   `max(0, .nan) == .nan` per IEEE 754).
//    Fix 3 (ChatFile, MEDIUM):      `formattedSize` negative
//                                   `file_size` rendering + new GB
//                                   branch for files ≥ 1 GiB.
//    Fix 4 (LanguageCatalog, MEDIUM): `option(for:)` now normalises
//                                   input the same way
//                                   `isSupported(code:)` does (case-
//                                   insensitive + first-2-chars), so
//                                   the two APIs agree on what counts
//                                   as a supported code.
//    Fix 5 (MemoryStats, MEDIUM):   `verifiedPercentage` clamped to
//                                   [0, 100] — the docstring already
//                                   documented that range, but the
//                                   implementation returned > 100 %
//                                   when `verified > total`.
//

import XCTest
import SwiftUI
import Combine
@testable import Synapse_Chat

// MARK: - ModelsHelpersReviewV2Tests

final class ModelsHelpersReviewV2Tests: XCTestCase {

    // MARK: - Fix 1: MemoryEntry.confidenceLabel NaN / Infinity + clamping

    /// Helper: builds a `MemoryEntry` with only the fields the test
    /// cares about, mirroring the construction style already used by
    /// `Synapse_ChatTests.testMemoryEntryConfidenceLabelEdgeCases`
    /// so the test fails for the right reason (not a missing arg).
    private func makeMemory(confidence: Double?) -> MemoryEntry {
        MemoryEntry(
            id: "test-id",
            content: "test",
            category: nil,
            tags: nil,
            source: nil,
            confidence: confidence,
            created_at: nil,
            updated_at: nil,
            verified: nil
        )
    }

    /// Regression test: before the fix, decoding a `MemoryEntry`
    /// whose `confidence` was `NaN` (e.g. because the backend
    /// serialised a Python `float('nan')` due to a division-by-zero
    /// bug in its confidence aggregation) and then accessing
    /// `confidenceLabel` would TRAP the process:
    ///
    ///     Fatal error: Double value cannot be converted to Int
    ///     because it is either outside of the valid range or not finite
    ///
    /// That trap would crash the entire Memory browser — the
    /// `MemoryEntryRow` and `MemoryDetailView` both call
    /// `confidenceLabel` during render — making one bad entry from
    /// `/memory` take down the whole screen.
    ///
    /// After the fix, `confidenceLabel` returns `nil` for NaN, so
    /// the row is simply skipped (matching the existing `nil`-hides-
    /// the-row contract in `MemoryBrowserView`).
    func testMemoryEntryConfidenceLabelReturnsNilForNaN() {
        let nan = makeMemory(confidence: .nan)
        XCTAssertNil(nan.confidenceLabel,
                     "NaN confidence must return nil (not crash) so the row is skipped in the UI")
    }

    /// Companion: +Infinity and -Infinity must also return `nil`
    /// rather than trapping on `Int(infinity * 100)`.
    func testMemoryEntryConfidenceLabelReturnsNilForInfinity() {
        let positiveInfinity = makeMemory(confidence: .infinity)
        XCTAssertNil(positiveInfinity.confidenceLabel,
                     "+Infinity confidence must return nil (not crash)")

        let negativeInfinity = makeMemory(confidence: -.infinity)
        XCTAssertNil(negativeInfinity.confidenceLabel,
                     "-Infinity confidence must return nil (not crash)")
    }

    /// Regression test: before the fix, an out-of-range finite
    /// `confidence` produced nonsense labels:
    ///
    ///     confidence: 1.5  → "150%"
    ///     confidence: -0.2 → "-20%"
    ///     confidence: 2.0  → "200%"
    ///
    /// The backend's `confidence` is documented as a probability in
    /// [0, 1]; values outside that range are backend bugs. The fix
    /// clamps to [0, 1] so the UI never shows "150%" or "-20%".
    func testMemoryEntryConfidenceLabelClampsOutOfRangeFiniteValues() {
        let aboveRange = makeMemory(confidence: 1.5)
        XCTAssertEqual(aboveRange.confidenceLabel, "100%",
                       "confidence=1.5 must clamp to '100%' (was '150%' before the fix)")

        let farAbove = makeMemory(confidence: 2.0)
        XCTAssertEqual(farAbove.confidenceLabel, "100%",
                       "confidence=2.0 must clamp to '100%' (was '200%' before the fix)")

        let belowRange = makeMemory(confidence: -0.2)
        XCTAssertEqual(belowRange.confidenceLabel, "0%",
                       "confidence=-0.2 must clamp to '0%' (was '-20%' before the fix)")

        let farBelow = makeMemory(confidence: -1.0)
        XCTAssertEqual(farBelow.confidenceLabel, "0%",
                       "confidence=-1.0 must clamp to '0%' (was '-100%' before the fix)")
    }

    /// Sanity check: the happy-path values (0.0, 1.0, 0.856) must
    /// still produce the same labels as before the fix. This guards
    /// against the clamp accidentally changing the rounding behaviour
    /// for in-range values.
    func testMemoryEntryConfidenceLabelHappyPathUnchanged() {
        XCTAssertEqual(makeMemory(confidence: 0.0).confidenceLabel, "0%",
                       "0.0 confidence must still produce '0%'")
        XCTAssertEqual(makeMemory(confidence: 1.0).confidenceLabel, "100%",
                       "1.0 confidence must still produce '100%'")
        XCTAssertEqual(makeMemory(confidence: 0.856).confidenceLabel, "85%",
                       "0.856 confidence must still produce '85%' (truncated, not rounded)")
        XCTAssertEqual(makeMemory(confidence: 0.5).confidenceLabel, "50%",
                       "0.5 confidence must produce '50%'")

        // The raw `confidence` is NOT mutated by `confidenceLabel` —
        // callers that need the unclamped value can still observe it.
        let clamped = makeMemory(confidence: 1.5)
        XCTAssertEqual(clamped.confidence, 1.5,
                       "confidenceLabel must NOT mutate the underlying confidence field")
    }

    /// Regression test for the JSON-decoding path: a backend that
    /// returns `"confidence": null` (rather than omitting the key)
    /// must still decode cleanly and produce a `nil` label. This
    /// mirrors the defensive-decoding philosophy already applied to
    /// every other optional field on `MemoryEntry`.
    func testMemoryEntryConfidenceLabelDecodesNullConfidenceAsNil() throws {
        let json = """
        {"id":"m1","content":"x","confidence":null}
        """.data(using: .utf8)!

        let entry = try JSONDecoder().decode(MemoryEntry.self, from: json)
        XCTAssertNil(entry.confidence,
                     "JSON null for confidence must decode as nil")
        XCTAssertNil(entry.confidenceLabel,
                     "Nil confidence must produce nil confidenceLabel (no crash)")
    }

    /// Regression test for the JSON-decoding path: a backend bug
    /// that returns `"confidence": NaN` (legal JSON via tokens like
    /// `NaN` if the server uses a permissive serializer; some Python
    /// JSON libraries do this) would previously have decoded the
    /// value successfully and then crashed the UI on first render.
    /// After the fix, the UI gracefully skips the row.
    ///
    /// `JSONDecoder` does NOT parse bare `NaN` tokens by default, so
    /// we test the entry-point directly: an `init(from:)` that
    /// accepts the field, plus the computed property that handles
    /// the resulting non-finite value.
    func testMemoryEntryConfidenceLabelHandlesNonFiniteFromCustomInit() {
        // Construct directly with NaN — this mirrors what a custom
        // `init(from:)` (or a future backend serializer that emits
        // NaN as a JSON number) would produce.
        let entry = MemoryEntry(
            id: "m1", content: "x", category: nil, tags: nil,
            source: nil, confidence: .nan, created_at: nil,
            updated_at: nil, verified: nil
        )
        // Must not crash; must return nil.
        XCTAssertNil(entry.confidenceLabel,
                     "NaN confidence (even when set via init) must produce nil confidenceLabel, not crash")
    }

    // MARK: - Fix 2: DebouncedSearch NaN / Infinity delay crash

    /// Regression test: before the fix, `DebouncedSearch(delay: .nan)`
    /// stored `NaN` as the delay because `max(0, .nan) == .nan` per
    /// IEEE 754 comparison rules (any comparison with NaN returns
    /// false, so `0 >= .nan ? 0 : .nan` evaluates to `.nan`). The
    /// first `schedule(_:)` call would then hit
    /// `UInt64(.nan * 1_000_000_000)`, which TRAPS:
    ///
    ///     Fatal error: Double value cannot be converted to UInt64
    ///     because it is either outside of the valid range or not finite
    ///
    /// After the fix, `init(delay:)` rejects non-finite values via
    /// `Double.isFinite` and clamps them to 0 (matching the existing
    /// "negative delay → 0" behaviour).
    @MainActor
    func testDebouncedSearchNaNDelayClampedToZero() async {
        let search = DebouncedSearch(delay: .nan)
        XCTAssertEqual(search.delay, 0,
                       "NaN delay must be clamped to 0 (not stored as NaN, which would crash schedule())")

        // schedule must not crash.
        search.schedule("nan-test")
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(search.debouncedQuery, "nan-test",
                       "With delay clamped to 0, the scheduled query must emit promptly")
    }

    /// Companion: +Infinity and -Infinity must also be clamped to 0.
    @MainActor
    func testDebouncedSearchInfinityDelayClampedToZero() async {
        let posInf = DebouncedSearch(delay: .infinity)
        XCTAssertEqual(posInf.delay, 0,
                       "+Infinity delay must be clamped to 0 (not stored, which would crash schedule())")
        posInf.schedule("pos-inf-test")
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(posInf.debouncedQuery, "pos-inf-test")

        let negInf = DebouncedSearch(delay: -.infinity)
        XCTAssertEqual(negInf.delay, 0,
                       "-Infinity delay must be clamped to 0")
        negInf.schedule("neg-inf-test")
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(negInf.debouncedQuery, "neg-inf-test")
    }

    /// Sanity check: the existing documented clamp behaviour for
    /// negative and zero delays must not regress.
    @MainActor
    func testDebouncedSearchNegativeAndZeroDelayStillClampToZero() {
        let negative = DebouncedSearch(delay: -0.5)
        XCTAssertEqual(negative.delay, 0,
                       "Negative delay must still be clamped to 0 (existing behaviour preserved)")

        let zero = DebouncedSearch(delay: 0)
        XCTAssertEqual(zero.delay, 0,
                       "Zero delay must pass through unchanged (existing behaviour preserved)")
    }

    /// Sanity check: a normal positive delay must pass through the
    /// new `isFinite && >= 0` guard unchanged.
    @MainActor
    func testDebouncedSearchPositiveFiniteDelayPassesThroughUnchanged() {
        let normal = DebouncedSearch(delay: 0.4)
        XCTAssertEqual(normal.delay, 0.4,
                       "Positive finite delay must pass through unchanged")

        let small = DebouncedSearch(delay: 0.05)
        XCTAssertEqual(small.delay, 0.05,
                       "Small positive finite delay must pass through unchanged")
    }

    // MARK: - Fix 3: ChatFile.formattedSize negative + GB branch

    /// Regression test: before the fix, a negative `file_size`
    /// (which the backend should never send, but a bug or schema
    /// drift could) produced nonsense labels like "-1 B" or "-2.5 KB".
    ///
    /// After the fix, negative sizes are clamped to 0, producing
    /// the same "0 B" label as a legitimately-empty file.
    func testChatFileFormattedSizeClampsNegativeToZero() {
        let minus1 = ChatFile(id: 1, message_id: 1, filename: "bug.bin",
                              mime_type: "application/octet-stream", file_size: -1)
        XCTAssertEqual(minus1.formattedSize, "0 B",
                       "Negative file_size (-1) must clamp to '0 B' (was '-1 B' before the fix)")

        let minusKB = ChatFile(id: 2, message_id: 1, filename: "bug.bin",
                               mime_type: "application/octet-stream", file_size: -2048)
        XCTAssertEqual(minusKB.formattedSize, "0 B",
                       "Negative file_size (-2048) must clamp to '0 B' (was '-2.0 KB' before the fix)")

        let minusMB = ChatFile(id: 3, message_id: 1, filename: "bug.bin",
                               mime_type: "application/octet-stream",
                               file_size: -5 * 1024 * 1024)
        XCTAssertEqual(minusMB.formattedSize, "0 B",
                       "Negative file_size (-5 MB) must clamp to '0 B' (was '-5.0 MB' before the fix)")
    }

    /// Regression test: before the fix, files ≥ 1 GiB rendered in
    /// megabytes — e.g. a 2 GB video attachment rendered as
    /// "2048.0 MB", which is unreadable. After the fix, a new GB
    /// branch handles files ≥ 1 GiB.
    func testChatFileFormattedSizeGigabytesBranch() {
        let exactly1GB = ChatFile(id: 1, message_id: 1, filename: "big.mp4",
                                  mime_type: "video/mp4",
                                  file_size: 1024 * 1024 * 1024)
        XCTAssertEqual(exactly1GB.formattedSize, "1.0 GB",
                       "Exactly 1 GiB must render as '1.0 GB' (was '1024.0 MB' before the fix)")

        let twoGB = ChatFile(id: 2, message_id: 1, filename: "bigger.mp4",
                             mime_type: "video/mp4",
                             file_size: 2 * 1024 * 1024 * 1024)
        XCTAssertEqual(twoGB.formattedSize, "2.0 GB",
                       "2 GiB must render as '2.0 GB' (was '2048.0 MB' before the fix)")

        let justUnder1GB = ChatFile(id: 3, message_id: 1, filename: "almost.mp4",
                                    mime_type: "video/mp4",
                                    file_size: 1024 * 1024 * 1024 - 1)
        XCTAssertEqual(justUnder1GB.formattedSize, "1024.0 MB",
                       "1 byte below 1 GiB must still render in MB (boundary check)")
    }

    /// Sanity check: the existing byte / KB / MB branches must not
    /// regress — pinning the documented boundaries from
    /// `Synapse_ChatTests.testChatFileFormattedSizeEdgeCases` here
    /// too so a future refactor of the GB branch can't silently
    /// shift the MB upper bound.
    func testChatFileFormattedSizeExistingBranchesUnchanged() {
        // Bytes branch.
        XCTAssertEqual(ChatFile(id: 1, message_id: 1, filename: "f",
                                mime_type: "", file_size: 0).formattedSize, "0 B")
        XCTAssertEqual(ChatFile(id: 2, message_id: 1, filename: "f",
                                mime_type: "", file_size: 512).formattedSize, "512 B")
        XCTAssertEqual(ChatFile(id: 3, message_id: 1, filename: "f",
                                mime_type: "", file_size: 1023).formattedSize, "1023 B")

        // KB branch.
        XCTAssertEqual(ChatFile(id: 4, message_id: 1, filename: "f",
                                mime_type: "", file_size: 1024).formattedSize, "1.0 KB")
        XCTAssertEqual(ChatFile(id: 5, message_id: 1, filename: "f",
                                mime_type: "", file_size: 2048).formattedSize, "2.0 KB")

        // MB branch.
        XCTAssertEqual(ChatFile(id: 6, message_id: 1, filename: "f",
                                mime_type: "",
                                file_size: 1024 * 1024).formattedSize, "1.0 MB")
        XCTAssertEqual(ChatFile(id: 7, message_id: 1, filename: "f",
                                mime_type: "",
                                file_size: 5 * 1024 * 1024).formattedSize, "5.0 MB")
    }

    // MARK: - Fix 4: LanguageCatalog.option(for:) consistency with isSupported

    /// Regression test: before the fix, `LanguageCatalog.option(for:)`
    /// did an EXACT-CASE comparison against `all[i].id`, while
    /// `LanguageCatalog.isSupported(code:)` was case-insensitive
    /// (and accepted region tags by taking the first 2 chars). That
    /// inconsistency meant a caller doing:
    ///
    ///     if LanguageCatalog.isSupported(code: userInput) {
    ///         let option = LanguageCatalog.option(for: userInput)
    ///         // ... assume `option` reflects userInput ...
    ///     }
    ///
    /// would get back English (the *fallback*) for inputs like "EN"
    /// or "en-US" — even though `isSupported` had just said the
    /// input WAS supported. The caller had no way to distinguish
    /// "user picked English" from "user picked 'EN' which we
    /// silently treat as English".
    ///
    /// After the fix, `option(for:)` normalises its input the same
    /// way `isSupported(code:)` does (lowercase + first 2 chars), so
    /// the two APIs agree on what counts as a supported code.
    func testLanguageCatalogOptionForIsCaseInsensitive() {
        // Upper-case input must match the lowercase catalog entry.
        XCTAssertEqual(LanguageCatalog.option(for: "EN").id, "en",
                       "Uppercase 'EN' must resolve to English (was: silently fell back to English before the fix)")
        XCTAssertEqual(LanguageCatalog.option(for: "DE").id, "de",
                       "Uppercase 'DE' must resolve to German (was: silently fell back to English)")
        XCTAssertEqual(LanguageCatalog.option(for: "AR").id, "ar",
                       "Uppercase 'AR' must resolve to Arabic (was: silently fell back to English)")

        // Mixed-case input must also match.
        XCTAssertEqual(LanguageCatalog.option(for: "De").id, "de",
                       "Mixed-case 'De' must resolve to German")
        XCTAssertEqual(LanguageCatalog.option(for: "fR").id, "fr",
                       "Mixed-case 'fR' must resolve to French")
    }

    /// Companion: region-tagged inputs like "en-US" or "de-DE"
    /// (which `Locale.preferredLanguages.first` produces, and which
    /// the HTTP `Accept-Language` convention uses) must resolve to
    /// the base language — matching `isSupported(code:)`'s
    /// documented behaviour.
    func testLanguageCatalogOptionForAcceptsRegionTags() {
        XCTAssertEqual(LanguageCatalog.option(for: "en-US").id, "en",
                       "'en-US' must resolve to English (was: silently fell back to English before the fix)")
        XCTAssertEqual(LanguageCatalog.option(for: "de-DE").id, "de",
                       "'de-DE' must resolve to German")
        XCTAssertEqual(LanguageCatalog.option(for: "zh-Hans-CN").id, "zh",
                       "'zh-Hans-CN' must resolve to Chinese")
        XCTAssertEqual(LanguageCatalog.option(for: "pt-BR").id, "pt",
                       "'pt-BR' must resolve to Portuguese")
    }

    /// Consistency contract: for every input where `isSupported`
    /// returns `true`, `option(for:)` MUST return a `LanguageOption`
    /// whose `id` matches the normalised input (NOT the English
    /// fallback). Before the fix, this contract was violated for
    /// any input that wasn't already lowercase 2-char.
    func testLanguageCatalogOptionForAndIsSupportedAreConsistent() {
        let inputs: [String] = [
            "en", "EN", "en-US",
            "de", "DE", "de-DE",
            "ar", "AR", "ar-SA",
            "zh", "ZH", "zh-Hans-CN",
            "fr", "FR", "fr-FR",
            "ja", "JA", "ja-JP"
        ]
        for input in inputs {
            XCTAssertTrue(LanguageCatalog.isSupported(code: input),
                          "Test premise: '\(input)' must be supported")
            let option = LanguageCatalog.option(for: input)
            let normalized = String(input.lowercased().prefix(2))
            XCTAssertEqual(option.id, normalized,
                           "option(for: '\(input)') must resolve to '\(normalized)', not the English fallback — isSupported(code:) said the input was supported, so option(for:) must agree")
        }
    }

    /// Sanity check: `option(for:)` must still return English for
    /// genuinely-unsupported codes (the documented fallback
    /// contract). The new normalisation does NOT change this.
    func testLanguageCatalogOptionForStillFallsBackToEnglishForUnknown() {
        XCTAssertEqual(LanguageCatalog.option(for: "xx").id, "en",
                       "Unknown 2-char code must still fall back to English")
        XCTAssertEqual(LanguageCatalog.option(for: "").id, "en",
                       "Empty string must still fall back to English")
        XCTAssertEqual(LanguageCatalog.option(for: "zzz").id, "en",
                       "3-char code must still fall back to English")
        XCTAssertEqual(LanguageCatalog.option(for: "xx-US").id, "en",
                       "Region-tagged unknown code must still fall back to English")
    }

    /// Sanity check: the existing happy-path behaviour for
    /// lowercase 2-char codes (which is what every existing test
    /// uses) must not regress.
    func testLanguageCatalogOptionForLowercaseTwoCharUnchanged() {
        for option in LanguageCatalog.all {
            let resolved = LanguageCatalog.option(for: option.id)
            XCTAssertEqual(resolved.id, option.id,
                           "Lowercase 2-char code '\(option.id)' must resolve to itself")
            XCTAssertEqual(resolved.nativeName, option.nativeName,
                           "Native name for '\(option.id)' must be preserved")
            XCTAssertEqual(resolved.isRTL, option.isRTL,
                           "RTL flag for '\(option.id)' must be preserved")
        }
    }

    // MARK: - Fix 5: MemoryStats.verifiedPercentage clamping

    /// Regression test: before the fix, `MemoryStats.verifiedPercentage`
    /// returned a value > 100 when `verified > total` (a backend
    /// bug — e.g. a race between the verified counter and the total
    /// counter on the server). The UI would then render the
    /// nonsensical label "150% verified".
    ///
    /// The docstring already documented the range as "0...100", but
    /// the implementation didn't enforce it. After the fix, the
    /// computation is clamped to [0, 100].
    func testMemoryStatsVerifiedPercentageClampsAbove100() {
        let aboveRange = MemoryStats(
            total: 10,
            categories: [:],
            priorities: [:],
            verified: 15,    // backend bug: verified > total
            unverified: 0
        )
        XCTAssertEqual(aboveRange.verifiedPercentage, 100,
                       "verified=15, total=10 must clamp to 100% (was 150% before the fix)")

        let farAbove = MemoryStats(
            total: 10,
            categories: [:],
            priorities: [:],
            verified: 100,   // extreme backend bug
            unverified: 0
        )
        XCTAssertEqual(farAbove.verifiedPercentage, 100,
                       "verified=100, total=10 must clamp to 100% (was 1000% before the fix)")
    }

    /// Companion: negative `verified` (also a backend bug) must
    /// clamp to 0% rather than producing "-50%".
    func testMemoryStatsVerifiedPercentageClampsBelow0() {
        let belowRange = MemoryStats(
            total: 10,
            categories: [:],
            priorities: [:],
            verified: -5,    // backend bug: negative verified count
            unverified: 15
        )
        XCTAssertEqual(belowRange.verifiedPercentage, 0,
                       "verified=-5, total=10 must clamp to 0% (was -50% before the fix)")
    }

    /// Sanity check: the happy-path percentages must not change.
    /// Pinning the values already asserted by
    /// `Synapse_ChatTests.testMemoryStatsVerifiedPercentage` and
    /// `ModelsHelpersReviewTests.testMemoryStatsHappyPathStillDecodes`
    /// so the clamp can't silently shift them.
    func testMemoryStatsVerifiedPercentageHappyPathUnchanged() {
        XCTAssertEqual(MemoryStats(total: 0, verified: 0, unverified: 0).verifiedPercentage, 0,
                       "total=0 must still return 0 (division-by-zero guard unchanged)")
        XCTAssertEqual(MemoryStats(total: 10, verified: 10, unverified: 0).verifiedPercentage, 100,
                       "All verified must still return 100")
        XCTAssertEqual(MemoryStats(total: 10, verified: 5, unverified: 5).verifiedPercentage, 50,
                       "Half verified must still return 50")
        XCTAssertEqual(MemoryStats(total: 10, verified: 0, unverified: 10).verifiedPercentage, 0,
                       "None verified must still return 0")
        XCTAssertEqual(MemoryStats(total: 100, verified: 80, unverified: 20).verifiedPercentage, 80,
                       "80 of 100 must still return 80")
    }

    /// The clamp must apply equally to values decoded from JSON
    /// (the actual production path), not just to instances built
    /// via the memberwise init. This guards against a future
    /// refactor that adds a custom `init(from:)` for `verified` /
    /// `unverified` and forgets to enforce the range.
    func testMemoryStatsVerifiedPercentageClampAppliesAfterDecoding() throws {
        // Backend bug: verified=15 but total=10.
        let json = """
        {"total":10,"verified":15,"unverified":0}
        """.data(using: .utf8)!

        let stats = try JSONDecoder().decode(MemoryStats.self, from: json)
        XCTAssertEqual(stats.verified, 15,
                       "Test premise: decoded verified must be 15 (we don't mutate the stored field)")
        XCTAssertEqual(stats.verifiedPercentage, 100,
                       "Decoded stats with verified>total must clamp to 100% via the computed property")
    }
}
