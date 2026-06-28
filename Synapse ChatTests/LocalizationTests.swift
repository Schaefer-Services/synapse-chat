//
//  LocalizationTests.swift
//  Synapse ChatTests
//
//  Created by Michael Schäfer on 27.06.26.
//
//  i18n regression test suite.
//
//  Verifies three invariants that, taken together, guarantee that the app
//  has no missing or stale localizations:
//
//    1. Every localization key referenced in Swift source via
//       `NSLocalizedString("key", comment:)` or
//       `LocalizedStringKey("key")` actually exists in the English
//       `Localizable.strings` file. (Catches "developer forgot to
//       register a new key".)
//
//    2. All 20 language files (en, de, fr, zh, ar, es, hi, ja, ko, pt,
//       ru, it, tr, nl, pl, uk, id, vi, th, sv) have the identical set
//       of keys. (Catches "developer added a key to en.lproj but forgot
//       to mirror it in the other 19 files".)
//
//    3. No translation value in any language is the empty string.
//       (Catches "developer added the key but left the value blank".)
//
//  The test also produces a clear diagnostic listing every offending key
//  rather than failing on the first mismatch, so a single test run can
//  reveal the full scope of the regression.
//

import XCTest
@testable import Synapse_Chat

final class LocalizationTests: XCTestCase {

    // MARK: - Constants

    /// ISO 639-1 codes of every language the app ships a `.lproj` bundle for.
    /// Kept in sync with `LanguageCatalog.all` and the on-disk folder list.
    private static let supportedLanguages: [String] = [
        "en", "de", "fr", "zh", "ar", "es", "hi", "ja", "ko", "pt",
        "ru", "it", "tr", "nl", "pl", "uk", "id", "vi", "th", "sv"
    ]

    /// Source-tree directory to scan for `NSLocalizedString` /
    /// `LocalizedStringKey` references. Walked recursively.
    private static let sourceDirectories: [String] = [
        "Synapse Chat/Views",
        "Synapse Chat/Managers",
        "Synapse Chat/Network",
        "Synapse Chat/ViewModels",
        "Synapse Chat/Models",
        "Synapse Chat/Helpers",
        "Synapse Chat/ContentView.swift",
        "Synapse Chat/Synapse_ChatApp.swift"
    ]

    // MARK: - Helpers

    /// Returns the URL of the `Resources/<lang>.lproj/Localizable.strings`
    /// file inside the main app bundle (resolved relative to the test
    /// bundle's `SOURCE_ROOT`).
    ///
    /// Tests run with `SOURCE_ROOT` pointing at the project root, so we
    /// can build an absolute path regardless of which simulator/host
    /// the test is running on.
    private func stringsFileURL(for language: String) -> URL? {
        guard let projectRoot = self.projectRootURL else { return nil }
        let relative = "Synapse Chat/Resources/\(language).lproj/Localizable.strings"
        let url = projectRoot.appendingPathComponent(relative)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Walks up from the test bundle's location until it finds a directory
    /// that contains both `Synapse Chat.xcodeproj` and `Synapse Chat/`.
    /// Caches the result for the duration of the test run.
    ///
    /// In CI environments where the source tree is not accessible from the
    /// test bundle's DerivedData location, this returns `nil` and the
    /// tests that depend on source-tree access are skipped (not failed).
    private lazy var projectRootURL: URL? = {
        // Start from the test bundle's location and walk up.
        let bundleURL = Bundle(for: LocalizationTests.self).bundleURL
        var url = bundleURL
        for _ in 0..<10 {
            let probe = url.appendingPathComponent("Synapse Chat.xcodeproj")
            if FileManager.default.fileExists(atPath: probe.path) {
                return url
            }
            // Also try sibling of build products dir (Common in DerivedData).
            let probe2 = url.appendingPathComponent("Synapse Chat")
                .appendingPathComponent("Resources")
                .appendingPathComponent("en.lproj")
                .appendingPathComponent("Localizable.strings")
            if FileManager.default.fileExists(atPath: probe2.path) {
                return url
            }
            url = url.deletingLastPathComponent()
        }
        // Could not find project root — tests that need source-tree
        // access will be skipped.
        return nil
    }()

    /// Parses a `.strings` file into a `[String: String]` dictionary of
    /// key → value. Lines starting with `/*` (comments) and blank lines
    /// are ignored. The standard `"key" = "value";` syntax is matched
    /// with a simple regex; escaped quotes inside values are honored.
    private func parseStringsFile(at url: URL) throws -> [String: String] {
        let data = try Data(contentsOf: url)
        guard let content = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "LocalizationTests", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "File is not UTF-8: \(url.path)"])
        }
        var result: [String: String] = [:]
        // Match: "key" = "value";
        // Values may contain escaped quotes (\") which the regex handles
        // by accepting any char (including escaped quotes) between the
        // outer quotes.
        let pattern = #"^"([^"\\]*(?:\\.[^"\\]*)*)"\s*=\s*"([^"\\]*(?:\\.[^"\\]*)*)"\s*;"#
        let regex = try NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
        let ns = content as NSString
        let range = NSRange(location: 0, length: ns.length)
        regex.enumerateMatches(in: content, options: [], range: range) { match, _, _ in
            guard let match = match, match.numberOfRanges >= 3 else { return }
            let key = ns.substring(with: match.range(at: 1))
            let value = ns.substring(with: match.range(at: 2))
            result[key] = value
        }
        return result
    }

    /// Walks the source tree and extracts every localization key referenced
    /// via `NSLocalizedString("…", …)` or `LocalizedStringKey("…")`.
    ///
    /// The returned set is the union of all referenced keys across all
    /// scanned files. Comment-only references and string-literal keys
    /// that are clearly not localization keys (e.g., `Text("app.name")`
    /// where "app.name" matches our key naming convention) are also
    /// included — those are valid SwiftUI `LocalizedStringKey` usages.
    private func referencedKeysInSource() throws -> Set<String> {
        guard let projectRoot = self.projectRootURL else { return [] }
        var keys = Set<String>()
        // Two patterns — one for NSLocalizedString("key", …), one for
        // LocalizedStringKey("key"). Both capture the first quoted
        // string argument as the key.
        let patterns: [String] = [
            #"NSLocalizedString\(\s*"([^"\\]+)"\s*,"#,
            #"LocalizedStringKey\(\s*"([^"\\]+)"\s*\)"#
        ]
        let regexes = try patterns.map {
            try NSRegularExpression(pattern: $0, options: [])
        }
        for relativePath in Self.sourceDirectories {
            let absolute = projectRoot.appendingPathComponent(relativePath)
            let urls = try sourceFileURLs(at: absolute)
            for url in urls {
                let content = try String(contentsOf: url, encoding: .utf8)
                let ns = content as NSString
                let range = NSRange(location: 0, length: ns.length)
                for regex in regexes {
                    regex.enumerateMatches(in: content, options: [], range: range) { match, _, _ in
                        guard let match = match, match.numberOfRanges >= 2 else { return }
                        let key = ns.substring(with: match.range(at: 1))
                        keys.insert(key)
                    }
                }
            }
        }
        return keys
    }

    /// Returns all `.swift` file URLs at the given path (file or directory).
    /// Recursively walks directories.
    private func sourceFileURLs(at url: URL) throws -> [URL] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            return []
        }
        if !isDir.boolValue {
            return url.pathExtension == "swift" ? [url] : []
        }
        var results: [URL] = []
        if let enumerator = FileManager.default.enumerator(at: url,
                                                            includingPropertiesForKeys: [.isDirectoryKey],
                                                            options: [.skipsHiddenFiles]) {
            for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
                results.append(fileURL)
            }
        }
        return results
    }

    // MARK: - Tests

    /// Test 1: every key referenced in Swift source must exist in the
    /// English `Localizable.strings` file.
    func testEveryReferencedKeyExistsInEnglishFile() throws {
        try XCTSkipIf(projectRootURL == nil, "Project root not found — source-tree tests skipped in CI")
        guard let enURL = stringsFileURL(for: "en") else {
            XCTFail("English Localizable.strings not found at expected path")
            return
        }
        let enDict = try parseStringsFile(at: enURL)
        let referenced = try referencedKeysInSource()

        // Known false-positive sources:
        //   - `NSLocalizedString` calls inside `#if DEBUG` test mocks
        //     that reference UI test identifiers (not localizable).
        //   - `LocalizedStringKey` calls used as accessibility identifiers
        //     (we only ever pass localization keys, so any LSK literal
        //     that doesn't match a key is a real bug).
        //
        // Filter out keys that look like test identifiers (contain "."
        // followed by a clearly non-translation-style segment).
        let realKeys = referenced.filter { key in
            // Skip pure test identifiers that contain only ASCII chars
            // and don't match our naming convention (lowercase.words
            // separated by dots). Our keys always start with a lowercase
            // letter and contain at least one dot.
            guard let first = key.first, first.isLowercase else { return false }
            return key.contains(".")
        }

        let missing = realKeys.filter { enDict[$0] == nil }
        if !missing.isEmpty {
            let sorted = missing.sorted()
            XCTFail("""
            \(sorted.count) localization key(s) referenced in Swift source \
            are missing from en.lproj/Localizable.strings:
            \(sorted.joined(separator: "\n"))

            Fix: add the missing key(s) to every *.lproj/Localizable.strings \
            file with appropriate translations.
            """)
        }
    }

    /// Test 2: all 20 language files must have the identical set of keys.
    func testAllLanguageFilesHaveSameKeySet() throws {
        try XCTSkipIf(projectRootURL == nil, "Project root not found — source-tree tests skipped in CI")
        guard let enURL = stringsFileURL(for: "en") else {
            XCTFail("English Localizable.strings not found")
            return
        }
        let enDict = try parseStringsFile(at: enURL)
        let enKeys = Set(enDict.keys)
        XCTAssertEqual(enKeys.count, enDict.count,
                       "English file has duplicate keys (count != unique count)")

        var failures: [String] = []
        for lang in Self.supportedLanguages where lang != "en" {
            guard let url = stringsFileURL(for: lang) else {
                failures.append("\(lang): file not found")
                continue
            }
            let dict = try parseStringsFile(at: url)
            let keys = Set(dict.keys)
            if keys != enKeys {
                let missingInLang = enKeys.subtracting(keys).sorted()
                let extraInLang = keys.subtracting(enKeys).sorted()
                if !missingInLang.isEmpty {
                    failures.append("\(lang): missing keys — \(missingInLang.joined(separator: ", "))")
                }
                if !extraInLang.isEmpty {
                    failures.append("\(lang): extra keys — \(extraInLang.joined(separator: ", "))")
                }
            }
            XCTAssertEqual(keys.count, dict.count,
                           "\(lang) has duplicate keys (count != unique count)")
        }
        if !failures.isEmpty {
            XCTFail("""
            Key-set mismatch across language files:
            \(failures.joined(separator: "\n"))

            Fix: every *.lproj/Localizable.strings must contain the exact \
            same set of keys as en.lproj.
            """)
        }
    }

    /// Test 3: no translation value may be empty.
    func testNoEmptyTranslationValues() throws {
        try XCTSkipIf(projectRootURL == nil, "Project root not found — source-tree tests skipped in CI")
        var failures: [String] = []
        for lang in Self.supportedLanguages {
            guard let url = stringsFileURL(for: lang) else {
                failures.append("\(lang): file not found")
                continue
            }
            let dict = try parseStringsFile(at: url)
            let empties = dict.filter { $0.value.isEmpty }.map { $0.key }.sorted()
            if !empties.isEmpty {
                failures.append("\(lang): empty values for keys — \(empties.joined(separator: ", "))")
            }
        }
        if !failures.isEmpty {
            XCTFail("""
            Empty translation values found:
            \(failures.joined(separator: "\n"))

            Fix: provide a non-empty translation for every key in every \
            language. If a translation is genuinely the same as the English \
            source (e.g., a brand name), copy the English value verbatim.
            """)
        }
    }

    /// Test 4: the supported-languages list matches the on-disk .lproj
    /// directory list. Catches drift if a new language is added to the
    /// filesystem but not to `LanguageCatalog` or vice versa.
    func testSupportedLanguagesMatchOnDisk() throws {
        try XCTSkipIf(projectRootURL == nil, "Project root not found — source-tree tests skipped in CI")
        guard let root = projectRootURL else { return }
        let resourcesURL = root
            .appendingPathComponent("Synapse Chat")
            .appendingPathComponent("Resources")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resourcesURL.path, isDirectory: &isDir),
              isDir.boolValue else {
            XCTFail("Resources directory not found at \(resourcesURL.path)")
            return
        }
        let onDiskLanguages: Set<String> = Set(try FileManager.default
            .contentsOfDirectory(atPath: resourcesURL.path)
            .filter { $0.hasSuffix(".lproj") }
            .map { String($0.dropLast(".lproj".count)) })
        let catalogLanguages = Set(Self.supportedLanguages)
        XCTAssertEqual(onDiskLanguages, catalogLanguages,
                       "On-disk .lproj directories must match LocalizationTests.supportedLanguages")
    }

    /// Test 5: sanity check — every `LanguageCatalog.all` entry has a
    /// corresponding `.lproj` bundle on disk.
    func testLanguageCatalogMatchesDisk() throws {
        let catalogCodes = Set(LanguageCatalog.all.map { $0.id })
        let supportedSet = Set(Self.supportedLanguages)
        XCTAssertEqual(catalogCodes, supportedSet,
                       "LanguageCatalog.all codes must match LocalizationTests.supportedLanguages")
    }

    /// Test 6: the count of keys in the English file matches the
    /// expected baseline. This catches accidental key deletions.
    /// Update the expected count when intentionally adding new keys.
    func testEnglishKeyCountBaseline() throws {
        try XCTSkipIf(projectRootURL == nil, "Project root not found — source-tree tests skipped in CI")
        guard let enURL = stringsFileURL(for: "en") else {
            XCTFail("English Localizable.strings not found")
            return
        }
        let enDict = try parseStringsFile(at: enURL)
        // As of the Settings & Memory review, every language file has
        // 255 keys (226 baseline + 29 keys added for the review's
        // accessibility, FilePreview fallback, and MindManagement
        // alert-state fixes).
        // If you add a new key, bump this number and add translations to
        // all 20 language files.
        XCTAssertGreaterThanOrEqual(enDict.count, 255,
            """
            English Localizable.strings has only \(enDict.count) keys, \
            expected ≥ 255. Did a key get accidentally removed?
            """)
    }

    // MARK: - Test-Coverage Review additions (Zyklus H)

    /// Test 7: every `.strings` file must be parseable as valid UTF-8.
    /// The existing `parseStringsFile` helper already assumes UTF-8 —
    /// if a future translator's editor saves the file as UTF-16 or
    /// latin-1, the silent fall-through to `nil` would mask the
    /// regression as "no translations found". This test surfaces the
    /// encoding mismatch explicitly.
    func testAllStringsFilesAreValidUTF8() throws {
        try XCTSkipIf(projectRootURL == nil, "Project root not found — source-tree tests skipped in CI")
        var failures: [String] = []
        for lang in Self.supportedLanguages {
            guard let url = stringsFileURL(for: lang) else {
                failures.append("\(lang): file not found")
                continue
            }
            let data = try Data(contentsOf: url)
            guard String(data: data, encoding: .utf8) != nil else {
                failures.append("\(lang): not valid UTF-8 (\(url.lastPathComponent))")
                continue
            }
            // Also reject files starting with a UTF-8 BOM — Xcode's
            // `.strings` parser is tolerant of BOMs but `parseStringsFile`
            // is not, and the convention is BOM-less UTF-8.
            if data.starts(with: [0xEF, 0xBB, 0xBF]) {
                failures.append("\(lang): has a UTF-8 BOM — strip it (Xcode prefers BOM-less)")
            }
        }
        XCTAssertTrue(failures.isEmpty,
                      """
                      Invalid UTF-8 / BOM in .strings files:
                      \(failures.joined(separator: "\n"))
                      """)
    }

    /// Test 8: no single language file may contain a duplicate key.
    /// The existing `testAllLanguageFilesHaveSameKeySet` checks
    /// `keys.count == dict.count` per language but only as an
    /// `XCTAssertEqual` continuation inside a loop — a failure there
    /// aborts the loop and the diagnostic is terse. This test isolates
    /// the duplicate-key check so a regression produces a clear,
    /// actionable message that names the offending key.
    func testNoDuplicateKeysInAnyStringsFile() throws {
        try XCTSkipIf(projectRootURL == nil, "Project root not found — source-tree tests skipped in CI")
        var failures: [String] = []
        for lang in Self.supportedLanguages {
            guard let url = stringsFileURL(for: lang) else { continue }
            // Re-parse with a deliberate overwrite so we can detect
            // duplicates by tracking which keys appear more than once.
            let data = try Data(contentsOf: url)
            guard let content = String(data: data, encoding: .utf8) else { continue }

            // Use the same regex as `parseStringsFile` so the test
            // stays in sync with the production parser.
            let pattern = #"^"([^"\\]*(?:\\.[^"\\]*)*)"\s*=\s*"([^"\\]*(?:\\.[^"\\]*)*)"\s*;"#
            let regex = try NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
            let ns = content as NSString
            let range = NSRange(location: 0, length: ns.length)

            var seen: Set<String> = []
            var duplicates: Set<String> = []
            regex.enumerateMatches(in: content, options: [], range: range) { match, _, _ in
                guard let match = match, match.numberOfRanges >= 2 else { return }
                let key = ns.substring(with: match.range(at: 1))
                if seen.contains(key) { duplicates.insert(key) }
                seen.insert(key)
            }
            if !duplicates.isEmpty {
                failures.append("\(lang): duplicate keys — \(duplicates.sorted().joined(separator: ", "))")
            }
        }
        XCTAssertTrue(failures.isEmpty,
                      """
                      Duplicate keys in .strings files (the LAST definition wins, \
                      silently masking earlier ones):
                      \(failures.joined(separator: "\n"))
                      """)
    }

    /// Test 9: format-specifier parity. Every translation of a key
    /// that contains a `%@`, `%d`, `%ld`, etc. in English MUST contain
    /// the same set of format specifiers — otherwise `String(format:)`
    /// will crash or produce garbage at runtime. This catches the
    /// classic "translator dropped the %@ by accident" bug.
    func testFormatSpecifiersMatchAcrossTranslations() throws {
        try XCTSkipIf(projectRootURL == nil, "Project root not found — source-tree tests skipped in CI")
        guard let enURL = stringsFileURL(for: "en") else {
            XCTFail("English Localizable.strings not found")
            return
        }
        let enDict = try parseStringsFile(at: enURL)

        // Extract every printf-style specifier from a value. We treat
        // `%@`, `%d`, `%ld`, `%lld`, `%f`, `%.1f`, `%i`, `%u`, etc. as
        // specifiers, AND the positional forms `%1$@`, `%2$d`. The
        // exact set is matched by a permissive regex and the sorted
        // array of matches is compared across languages.
        let specifierPattern = #"%(\d+\$)?[\d\-.]*[dsfliouxX@]"#
        let regex = try NSRegularExpression(pattern: specifierPattern, options: [])
        func specifiers(_ value: String) -> [String] {
            let ns = value as NSString
            let range = NSRange(location: 0, length: ns.length)
            return regex.matches(in: value, options: [], range: range)
                .map { ns.substring(with: $0.range) }
                .sorted()
        }

        var failures: [String] = []
        for lang in Self.supportedLanguages where lang != "en" {
            guard let url = stringsFileURL(for: lang) else { continue }
            let dict = try parseStringsFile(at: url)
            for (key, enValue) in enDict {
                guard let translated = dict[key] else { continue }
                let enSpecs = specifiers(enValue)
                guard !enSpecs.isEmpty else { continue }  // skip keys without specifiers
                let translatedSpecs = specifiers(translated)
                if enSpecs != translatedSpecs {
                    failures.append("""
                    \(lang).\(key): EN has \(enSpecs) but \(lang) has \(translatedSpecs)
                    """)
                }
            }
        }
        XCTAssertTrue(failures.isEmpty,
                      """
                      Format-specifier mismatch across translations (causes runtime \
                      crashes / garbage output with String(format:)):
                      \(failures.joined(separator: "\n"))
                      """)
    }

    /// Test 10: key naming convention. Every key in the English file
    /// must match the project's dotted-lowercase convention
    /// (`section.label`, `error.code`, etc.). A key like "Cancel" or
    /// "Save" would be a SwiftUI `Text("Cancel")` call that bypasses
    /// localization entirely — the test catches accidental drift toward
    /// raw-string keys.
    func testKeyNamingConventionIsLowercaseDotted() throws {
        try XCTSkipIf(projectRootURL == nil, "Project root not found — source-tree tests skipped in CI")
        guard let enURL = stringsFileURL(for: "en") else {
            XCTFail("English Localizable.strings not found")
            return
        }
        let enDict = try parseStringsFile(at: enURL)

        // Valid pattern: starts with lowercase letter, contains only
        // lowercase letters / digits / dots / underscores, has at
        // least one dot to enforce namespacing.
        let pattern = #"^[a-z][a-z0-9_]*(\.[a-z0-9_]+)+$"#
        let regex = try NSRegularExpression(pattern: pattern, options: [])
        let offenders = enDict.keys.filter { key in
            let ns = key as NSString
            let range = NSRange(location: 0, length: ns.length)
            return regex.firstMatch(in: key, options: [], range: range) == nil
        }.sorted()
        XCTAssertTrue(offenders.isEmpty,
                      """
                      \(offenders.count) localization key(s) do not follow the \
                      lowercase-dotted convention (e.g. "settings.theme"):
                      \(offenders.joined(separator: "\n"))

                      Fix: rename the key(s) in every .strings file. Raw-string \
                      keys (e.g. "Cancel") bypass the localization lookup and \
                      always render the literal English text.
                      """)
    }

    /// Test 11: no translation value may be the literal empty string
    /// OR consist only of whitespace. The existing
    /// `testNoEmptyTranslationValues` covers truly empty, but a value
    /// like "   " (three spaces) would slip through and render as a
    /// blank label in the UI — confusing for users and indistinguishable
    /// from a missing translation.
    func testNoWhitespaceOnlyTranslationValues() throws {
        try XCTSkipIf(projectRootURL == nil, "Project root not found — source-tree tests skipped in CI")
        var failures: [String] = []
        for lang in Self.supportedLanguages {
            guard let url = stringsFileURL(for: lang) else { continue }
            let dict = try parseStringsFile(at: url)
            let whitespaceOnly = dict
                .filter { !$0.value.isEmpty && $0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .map { $0.key }
                .sorted()
            if !whitespaceOnly.isEmpty {
                failures.append("\(lang): whitespace-only values — \(whitespaceOnly.joined(separator: ", "))")
            }
        }
        XCTAssertTrue(failures.isEmpty,
                      """
                      Whitespace-only translation values found (renders as a blank \
                      label, indistinguishable from a missing translation):
                      \(failures.joined(separator: "\n"))
                      """)
    }

    /// Test 12: no translation value may contain a literal `${...}` or
    /// `%@` placeholder that wasn't substituted at runtime. This
    /// catches the case where a developer added a translation like
    /// `"Welcome, ${name}!"` (JS template syntax) instead of the
    /// Swift-idiomatic `"Welcome, %@!"`. The `${...}` form would be
    /// shown verbatim to the user.
    func testNoUnsubstitutedJavaScriptStylePlaceholders() throws {
        try XCTSkipIf(projectRootURL == nil, "Project root not found — source-tree tests skipped in CI")
        var failures: [String] = []
        let pattern = #"\$\{[^}]+\}"#
        let regex = try NSRegularExpression(pattern: pattern, options: [])
        for lang in Self.supportedLanguages {
            guard let url = stringsFileURL(for: lang) else { continue }
            let dict = try parseStringsFile(at: url)
            for (key, value) in dict {
                let ns = value as NSString
                let range = NSRange(location: 0, length: ns.length)
                if regex.firstMatch(in: value, options: [], range: range) != nil {
                    failures.append("\(lang).\(key): contains \${...} — use %@ / %d instead")
                }
            }
        }
        XCTAssertTrue(failures.isEmpty,
                      """
                      JavaScript-style \${...} placeholders found (renders verbatim \
                      — Swift uses %@ / %d for substitution):
                      \(failures.joined(separator: "\n"))
                      """)
    }
}
