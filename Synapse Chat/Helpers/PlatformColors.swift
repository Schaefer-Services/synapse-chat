//
//  PlatformColors.swift
//  Synapse Chat
//
//  Cross-platform semantic colors for iOS 15+ and macOS 15+.
//

import SwiftUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

extension Color {
    /// Primary background color (equivalent to systemBackground on iOS).
    static var appBackground: Color {
        #if os(iOS)
        return Color(UIColor.systemBackground)
        #else
        return Color(NSColor.windowBackgroundColor)
        #endif
    }

    /// Secondary background (grouped / inset style).
    static var appSecondaryBackground: Color {
        #if os(iOS)
        return Color(UIColor.secondarySystemBackground)
        #else
        return Color(NSColor.controlBackgroundColor)
        #endif
    }

    /// Tertiary background (deeper inset / card backgrounds).
    static var appTertiaryBackground: Color {
        #if os(iOS)
        return Color(UIColor.tertiarySystemBackground)
        #else
        return Color(NSColor.underPageBackgroundColor)
        #endif
    }
}

extension ThemeMode {
    /// Map ThemeMode to SwiftUI ColorScheme (nil = follow system).
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }
}
