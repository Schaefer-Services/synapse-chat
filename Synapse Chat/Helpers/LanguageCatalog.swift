//
//  LanguageCatalog.swift
//  Synapse Chat
//
//  Static catalog of the 20 languages supported by Synapse.
//  Used by the SettingsView language picker.
//

import Foundation

struct LanguageOption: Identifiable, Hashable, Sendable {
    let id: String          // ISO 639-1 code, e.g. "en"
    let name: String        // English name, e.g. "English"
    let nativeName: String  // Native name, e.g. "English" or "Deutsch"
    let isRTL: Bool
}

enum LanguageCatalog {
    /// All 20 supported languages, ordered by approximate speaker reach.
    static let all: [LanguageOption] = [
        LanguageOption(id: "en", name: "English",       nativeName: "English",            isRTL: false),
        LanguageOption(id: "zh", name: "Chinese",       nativeName: "中文",                isRTL: false),
        LanguageOption(id: "hi", name: "Hindi",         nativeName: "हिन्दी",               isRTL: false),
        LanguageOption(id: "es", name: "Spanish",       nativeName: "Español",            isRTL: false),
        LanguageOption(id: "fr", name: "French",        nativeName: "Français",           isRTL: false),
        LanguageOption(id: "ar", name: "Arabic",        nativeName: "العربية",            isRTL: true),
        LanguageOption(id: "pt", name: "Portuguese",    nativeName: "Português",          isRTL: false),
        LanguageOption(id: "ru", name: "Russian",       nativeName: "Русский",            isRTL: false),
        LanguageOption(id: "ja", name: "Japanese",      nativeName: "日本語",              isRTL: false),
        LanguageOption(id: "de", name: "German",        nativeName: "Deutsch",            isRTL: false),
        LanguageOption(id: "it", name: "Italian",       nativeName: "Italiano",           isRTL: false),
        LanguageOption(id: "ko", name: "Korean",        nativeName: "한국어",               isRTL: false),
        LanguageOption(id: "nl", name: "Dutch",         nativeName: "Nederlands",         isRTL: false),
        LanguageOption(id: "pl", name: "Polish",        nativeName: "Polski",             isRTL: false),
        LanguageOption(id: "tr", name: "Turkish",       nativeName: "Türkçe",             isRTL: false),
        LanguageOption(id: "sv", name: "Swedish",       nativeName: "Svenska",            isRTL: false),
        LanguageOption(id: "vi", name: "Vietnamese",    nativeName: "Tiếng Việt",         isRTL: false),
        LanguageOption(id: "th", name: "Thai",          nativeName: "ไทย",                 isRTL: false),
        LanguageOption(id: "id", name: "Indonesian",    nativeName: "Bahasa Indonesia",   isRTL: false),
        LanguageOption(id: "uk", name: "Ukrainian",     nativeName: "Українська",         isRTL: false),
    ]

    /// Convenience: list of language codes only.
    static let codes: [String] = all.map { $0.id }

    /// Looks up a LanguageOption by code. Falls back to English.
    ///
    /// The input is normalised to mirror `isSupported(code:)`:
    /// case-insensitive, and only the first 2 chars are considered.
    /// This keeps the two APIs consistent — without it,
    /// `isSupported("EN")` returns `true` but `option(for: "EN")`
    /// would return English (the *fallback*) instead of the actual
    /// English `LanguageOption`, and similarly `option(for: "en-US")`
    /// would silently fall back to English even though the user
    /// explicitly chose an English variant.
    ///
    /// Callers that need to distinguish "user picked English" from
    /// "user picked an unsupported code" should consult
    /// `isSupported(code:)` first — that returns `false` for unknown
    /// codes, whereas this method always returns *some* option.
    static func option(for code: String) -> LanguageOption {
        let normalized = String(code.lowercased().prefix(2))
        return all.first(where: { $0.id == normalized }) ?? all[0]
    }

    /// True when `code` is one of the supported ISO 639-1 codes in
    /// `all`. Use this to validate persisted / external input
    /// (e.g. deep-link parameters, UserDefaults values, server
    /// `Accept-Language` headers) BEFORE calling `option(for:)`,
    /// which silently falls back to English for unknown codes —
    /// making it impossible for callers to distinguish "user picked
    /// English" from "user picked an unsupported code".
    ///
    /// The check is case-insensitive on the input to match the
    /// HTTP `Accept-Language` convention, but the comparison
    /// against `all[i].id` is exact-case (the catalog's `id`s are
    /// already lowercase ISO 639-1).
    static func isSupported(code: String) -> Bool {
        let normalized = code.lowercased()
        // Only consider the first 2 chars so inputs like "en-US"
        // or "de-DE" still match the ISO 639-1 entry.
        let prefix = String(normalized.prefix(2))
        return all.contains { $0.id == prefix }
    }
}
