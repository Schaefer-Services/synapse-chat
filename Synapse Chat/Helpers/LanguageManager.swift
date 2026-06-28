//
//  LanguageManager.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 27.06.26.
//
//  Runtime language switcher.
//
//  WHY THIS EXISTS
//  ---------------
//  SwiftUI's `Text(LocalizedStringKey)` and `NSLocalizedString` look
//  up translations via `Bundle.main.localizedString(forKey:value:table:)`.
//  That method always uses the bundle's *preferred localisation*,
//  which is determined by the device locale at app launch — it does
//  NOT consult `UserDefaults` or SwiftUI's `\.locale` environment.
//
//  Consequence: the Settings → Language picker persisted the user's
//  choice to `UserDefaults`, but the choice had no observable effect
//  at runtime. The user could pick "Deutsch" and the picker stayed
//  on "Deutsch" across launches, but every label in the app still
//  rendered in the device's system language.
//
//  THE FIX
//  -------
//  `LanguageManager` swizzles `Bundle.main.localizedString(forKey:
//  value: table:)` once at app launch. After swizzling, every call
//  to `NSLocalizedString` / `LocalizedStringKey` looks up the user's
//  selected language first, falling back to the system behaviour
//  when no translation is found.
//
//  When the user changes the language in Settings, `setLanguage(_:)`
//  updates the override and posts `.languageDidChange`. SwiftUI
//  views that observe this notification re-render — there is no
//  need to restart the app.
//
//  WHY SWIZZLING IS THE RIGHT TOOL HERE
//  ------------------------------------
//  The alternative — replacing every `NSLocalizedString` call site
//  with a custom helper that looks up the bundle for the chosen
//  language — would be invasive, error-prone, and impossible to
//  enforce for future code. Apple's own frameworks (QuickLook,
//  UIDocumentInteractionController, system sheet buttons) also call
//  `Bundle.main.localizedString` under the hood, and they wouldn't
//  be routed through a custom helper. Swizzling is the only way to
//  influence those lookups too.
//
//  The swizzle is installed exactly once per process and only
//  affects `Bundle.main` (not other bundles). The original
//  implementation is preserved as a fallback so the app's behaviour
//  reverts to system-default when the override is cleared.
//
//  CONCURRENCY
//  -----------
//  `LanguageManager` is `@MainActor`-isolated because the override
//  is published to SwiftUI. The swizzle itself is installed with a
//  one-time `dispatch_once`-equivalent (`static let` initialization
//  inside `installSwizzleIfNeeded()`), so the swizzle is in place
//  before any `Bundle.main.localizedString` call could race with a
//  write.
//

import Foundation
import Combine
import SwiftUI

extension Notification.Name {
    /// Posted by `LanguageManager` whenever the active language
    /// changes. SwiftUI views that display localised strings can
    /// observe this to trigger a re-render even when their
    /// `@StateObject` `SettingsViewModel` is otherwise unchanged.
    static let languageDidChange = Notification.Name("synapse.language.languageDidChange")
}

@MainActor
final class LanguageManager: ObservableObject {

    /// Shared singleton. The swizzle is installed on first access
    /// (via `init`), which happens at app launch.
    static let shared = LanguageManager()

    /// UserDefaults key that holds the override language code
    /// (ISO 639-1, e.g. "de"). Empty / missing means "follow
    /// system".
    nonisolated private static let overrideKey = "synapse.language.override"

    /// The currently active language code, or `nil` to follow the
    /// system locale.
    @Published private(set) var currentLanguage: String?

    /// The bundle for the currently active language, loaded lazily
    /// from the app bundle's `.lproj` directories. Falls back to
    /// `Bundle.main` when no override is set.
    private var overrideBundle: Bundle?

    private init() {
        // Install the swizzle BEFORE reading the stored override,
        // because reading the override triggers the swizzled
        // `localizedString` path through the `Bundle` lookup in
        // `Self.loadOverrideBundle`.
        // Accessing the static let triggers its lazy initialization
        // (dispatch_once equivalent).
        _ = Self.installSwizzleIfNeeded
        let stored = UserDefaults.standard.string(forKey: Self.overrideKey)
        self.currentLanguage = (stored?.isEmpty == false) ? stored : nil
        self.overrideBundle = Self.loadOverrideBundle(for: self.currentLanguage)
        // Point the swizzled implementation at our override bundle.
        Self.activeOverrideBundle = self.overrideBundle
    }

    /// Sets the active language. Pass `nil` to follow the system
    /// locale.
    ///
    /// Side effects:
    ///   1. Persists the choice to `UserDefaults`.
    ///   2. Updates the static `activeOverrideBundle` used by the
    ///      swizzled `Bundle.main.localizedString`.
    ///   3. Posts `.languageDidChange` so SwiftUI views re-render.
    func setLanguage(_ code: String?) {
        let normalized = (code?.isEmpty == false) ? code : nil
        if let normalized = normalized {
            UserDefaults.standard.set(normalized, forKey: Self.overrideKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.overrideKey)
        }
        currentLanguage = normalized
        overrideBundle = Self.loadOverrideBundle(for: normalized)
        Self.activeOverrideBundle = overrideBundle
        NotificationCenter.default.post(name: .languageDidChange, object: nil)
    }

    // MARK: - Swizzle

    /// The bundle that the swizzled `Bundle.main.localizedString`
    /// should consult first. `nil` means "use the system default"
    /// (i.e. `Bundle.main` itself).
    ///
    /// `nonisolated(unsafe)` because the value is written only from
    /// `MainActor` (in `init` and `setLanguage`) but read from any
    /// thread inside the swizzled method. Reads of `Bundle` are
    /// documented as thread-safe by Apple.
    ///
    /// `internal` (not `private`) so the Bundle extension at the
    /// bottom of this file can read it. The Bundle extension lives
    /// in the same file but is a different type than
    /// `LanguageManager`, so Swift's `private` would hide it.
    nonisolated(unsafe) internal static var activeOverrideBundle: Bundle?

    /// Installs the swizzle exactly once per process. The `static
    /// let` initialiser is guarded by Swift's runtime, which makes
    /// this the equivalent of `dispatch_once`.
    nonisolated private static let installSwizzleIfNeeded: Void = {
        let original = class_getInstanceMethod(Bundle.self, #selector(Bundle.localizedString(forKey:value:table:)))
        let swizzled = class_getInstanceMethod(Bundle.self, #selector(Bundle.synapse_localizedString(forKey:value:table:)))
        guard let original = original, let swizzled = swizzled else { return }
        method_exchangeImplementations(original, swizzled)
    }()

    /// Loads the `.lproj` bundle for the given language code from
    /// the main bundle. Returns `nil` when `code` is `nil` or the
    /// requested `.lproj` directory doesn't exist (in which case the
    /// swizzle falls back to `Bundle.main`).
    nonisolated private static func loadOverrideBundle(for code: String?) -> Bundle? {
        guard let code = code, !code.isEmpty else { return nil }
        if let path = Bundle.main.path(forResource: code, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle
        }
        return nil
    }
}

// MARK: - Bundle swizzle

extension Bundle {

    /// Swizzled replacement for `localizedString(forKey:value:table:)`.
    ///
    /// Because `method_exchangeImplementations` swaps the two method
    /// implementations, calling `synapse_localizedString` from
    /// inside this method actually invokes the ORIGINAL
    /// implementation — this is the standard Objective-C swizzle
    /// idiom. We use that to fall back to the system lookup when the
    /// override bundle doesn't have a translation for the key.
    @objc func synapse_localizedString(forKey key: String, value: String?, table: String?) -> String {
        // Only intercept `Bundle.main` — other bundles (e.g.
        // third-party SDKs) should continue to use their own
        // localisation logic.
        if self == Bundle.main {
            if let override = LanguageManager.activeOverrideBundle {
                // Look up the override bundle first, passing `value: nil`
                // so the override returns the KEY ITSELF when the key
                // isn't found (rather than the caller's `value`
                // fallback). That gives us a reliable "key not found"
                // signal: if the returned string differs from `key`,
                // the override bundle has a translation; otherwise we
                // fall through to `Bundle.main`'s original lookup.
                //
                // Without this `value: nil` override, a caller who
                // passed a non-nil `value` would short-circuit the
                // fallback and we'd never consult `Bundle.main`'s
                // system-language strings.
                let overrideResult = override.synapse_localizedString(forKey: key, value: nil, table: table)
                if overrideResult != key {
                    return overrideResult
                }
            }
        }
        // Call the original implementation (which we swapped with
        // this method). The naming is counter-intuitive but standard
        // for swizzling: `synapse_localizedString` now points to the
        // ORIGINAL `localizedString` implementation.
        return self.synapse_localizedString(forKey: key, value: value, table: table)
    }
}
