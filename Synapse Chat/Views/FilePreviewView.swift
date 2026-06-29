//
//  FilePreviewView.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 26.06.26.
//
//  SwiftUI bridge to the platform's native file-preview mechanism.
//
//  - iOS / tvOS: wraps `QLPreviewController` via `UIViewControllerRepresentable`.
//    For file types QuickLook cannot preview (e.g. `.zip`, `.tar`,
//    `.exe`, proprietary binary formats), a fallback UI is shown
//    with the file metadata and an "Open In…" button that presents
//    a `UIDocumentInteractionController` so the user can hand the
//    file off to another app that does support it.
//  - macOS: opens the file with the default system application via
//    `NSWorkspace.shared.open(_:)`. (QuickLook on macOS would require a
//    `QLPreviewPanel` which is single-window and conflicts with SwiftUI
//    lifecycle management; the system default viewer covers PDF, images,
//    text, etc. and is the idiomatic macOS behaviour.)
//
//  The view is presented as a SwiftUI sheet from `ChatView` after a
//  successful download.
//
//  Review fix (Settings & Memory review):
//    F.1  Previously every file was handed to `QLPreviewController`
//         regardless of whether QuickLook could actually render it.
//         For un-previewable types (zips, archives, executables,
//         proprietary formats) the user saw a blank controller with
//         an opaque "Cannot preview file" placeholder and no way to
//         recover. We now check `QLPreviewController.canPreview(_:)`
//         up-front and route un-previewable items to a fallback UI
//         that shows the filename, size, and an "Open In…" button
//         (which on iOS presents `UIDocumentInteractionController`).
//
//  Review fix (round 2):
//    F.2  `OpenInShareSheet` (iOS) leaked its `UIDocumentInteractionController`
//         — it was created as a local variable in `updateUIViewController`
//         and immediately released, which is a documented crash/blank-menu
//         bug (Apple requires the caller to retain the controller for the
//         lifetime of the menu). Fixed by storing the controller on the
//         Coordinator. Also guarded the presentation so a re-render of
//         `updateUIViewController` can't stack a second menu, and wired
//         `documentInteractionControllerDidDismissOpenInMenu` to dismiss
//         the SwiftUI sheet that hosts the representable — previously the
//         user dismissed the Open In menu and was left staring at an
//         empty sheet with no way to close it short of swiping it away.
//    F.3  `FileQuickLookController` never wired `QLPreviewControllerDelegate`,
//         so when the user tapped the system Done button the QL controller
//         dismissed itself but the SwiftUI sheet's `isPresented` binding
//         stayed `true`, leaving an empty sheet on screen. The Coordinator
//         now conforms to `QLPreviewControllerDelegate` and flips
//         `isPresented = false` in `previewControllerDidDismiss(_:)`.
//    F.4  `FilePreviewMacView` called `NSWorkspace.shared.open(fileURL)`
//         in `.onAppear` with no guard, so any SwiftUI re-render that
//         re-fired `onAppear` (e.g. focus changes, parent state churn)
//         would open a second copy of the file in the default app.
//         A `@State didOpen` flag now ensures the file is opened at most
//         once per sheet presentation.
//    F.5  `FilePreviewFallbackView` wrapped its whole `VStack` in
//         `.accessibilityElement(children: .combine)`, which on iOS
//         15/16 reliably hides the inner "Open In…" and "Close"
//         buttons from VoiceOver (they get merged into the parent
//         label and are no longer individually actionable). Switched
//         to `.contain` so the container provides a grouping context
//         while the buttons remain independently focusable.
//
//  Review fix (round 3):
//    F.6  `FilePreviewBodyView.canPreview` defaulted to `true` and was
//         only corrected in `.onAppear`. For an un-previewable file
//         (e.g. `.zip`, `.exe`) this meant the `FileQuickLookController`
//         was instantiated for the first body evaluation and then
//         replaced by `FilePreviewFallbackView` on the next runloop
//         turn — a one-frame flash of an empty QuickLook controller
//         (and on some devices an "Cannot preview file" placeholder
//         from QL itself before the swap). The check is now performed
//         synchronously in `init` via `FilePreviewHelper.canPreview`,
//         so the correct child view is rendered on the very first
//         body evaluation. `FilePreviewHelper.initialCanPreviewState`
//         is extracted as a thin static wrapper so the init logic can
//         be unit-tested without instantiating the SwiftUI view.
//    F.7  `FilePreviewHelper.formattedFileSize(at:)` configured
//         `ByteCountFormatter.allowedUnits` to `[.useKB, .useMB, .useGB]`,
//         which means files smaller than 1 KB were rendered as
//         "0 KB" (the formatter is forbidden from using the bytes
//         unit). For a 200-byte `.sh` script or a 500-byte `.pem`
//         certificate the user saw "0 KB" — technically correct but
//         misleading, and especially confusing in the fallback UI
//         which is the only place the user can see the size at all.
//         Added `.useBytes` so the formatter picks the most
//         appropriate unit for any file size.
//

import SwiftUI
#if canImport(QuickLook)
import QuickLook
#endif
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// Lightweight wrapper that pairs a local file URL with a unique
/// identifier, so it can drive SwiftUI's `.sheet(item:)` without
/// retroactively conforming the stdlib `URL` type to `Identifiable`
/// (which would require `@retroactive` + `public` and risks future
/// conflicts if Foundation ever adds its own `Identifiable` conformance).
struct PreviewItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// Presents a local file URL using the platform's native preview.
struct FilePreviewView: View {
    let fileURL: URL
    @Binding var isPresented: Bool

    var body: some View {
        #if os(iOS) || os(tvOS)
        FilePreviewBodyView(fileURL: fileURL, isPresented: $isPresented)
            .ignoresSafeArea()
        #elseif os(macOS)
        FilePreviewMacView(fileURL: fileURL, isPresented: $isPresented)
        #else
        VStack {
            Image(systemName: "doc")
                .font(.largeTitle)
            Text(LocalizedStringKey("filepreview.not_available"))
                .foregroundColor(.secondary)
            Button(LocalizedStringKey("common.close")) { isPresented = false }
                .accessibilityLabel(NSLocalizedString("common.close", comment: ""))
        }
        .padding()
        #endif
    }
}

#if os(iOS) || os(tvOS)
/// Decides whether to present QuickLook or the fallback UI based on
/// whether `QLPreviewController` can preview the file at `fileURL`.
private struct FilePreviewBodyView: View {
    let fileURL: URL
    @Binding var isPresented: Bool

    // F.6: `canPreview` is now computed synchronously in `init`
    // (via `FilePreviewHelper.initialCanPreviewState`) so the correct
    // child view is rendered on the very first body evaluation. The
    // previous design defaulted this to `true` and corrected it in
    // `.onAppear`, which flashed an empty QuickLook controller for
    // one frame on un-previewable files (and on some devices showed
    // QL's own "Cannot preview file" placeholder before the swap).
    @State private var canPreview: Bool
    @State private var showingOpenIn: Bool = false

    init(fileURL: URL, isPresented: Binding<Bool>) {
        self.fileURL = fileURL
        self._isPresented = isPresented
        // F.6: Compute the initial previewability synchronously.
        // `FilePreviewHelper.canPreview` is a pure extension-set
        // lookup (no I/O), so this is cheap and safe to call from
        // `init`. Wrapping it in `initialCanPreviewState` keeps the
        // init logic unit-testable.
        self._canPreview = State(
            initialValue: FilePreviewHelper.initialCanPreviewState(fileURL: fileURL)
        )
    }

    var body: some View {
        Group {
            if canPreview {
                FileQuickLookController(fileURL: fileURL, isPresented: $isPresented)
            } else {
                FilePreviewFallbackView(
                    fileURL: fileURL,
                    isPresented: $isPresented,
                    showingOpenIn: $showingOpenIn
                )
            }
        }
        // The "Open In…" sheet lives here so it can be presented
        // above whichever child view is currently showing.
        // iOS-only: UIDocumentInteractionController is unavailable
        // on tvOS, so the "Open In…" button is hidden there and the
        // sheet is never triggered.
        //
        // F.2: `showingOpenIn` is passed into `OpenInShareSheet` as a
        // binding so the representable can dismiss the SwiftUI sheet
        // when the user dismisses the Open In menu — previously the
        // user was left staring at an empty host view controller.
        #if os(iOS)
        .sheet(isPresented: $showingOpenIn) {
            OpenInShareSheet(url: fileURL, isPresented: $showingOpenIn)
                .accessibilityLabel(NSLocalizedString("filepreview.open_in", comment: ""))
        }
        #endif
    }
}

/// Fallback UI shown when `QLPreviewController` cannot preview the
/// file. Displays the filename, file size, and an "Open In…" button
/// that hands the file off to another app via
/// `UIDocumentInteractionController` (wrapped in a `UIViewController
/// Representable`).
///
/// On tvOS, `UIDocumentInteractionController` is unavailable, so the
/// "Open In…" button is hidden and only the "Close" button is shown.
private struct FilePreviewFallbackView: View {
    let fileURL: URL
    @Binding var isPresented: Bool
    @Binding var showingOpenIn: Bool

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "doc.fill")
                .font(.system(size: 56))
                .foregroundColor(.accentColor)
                .accessibilityHidden(true)

            Text(LocalizedStringKey("filepreview.cannot_preview.title"))
                .font(.headline)
                .multilineTextAlignment(.center)

            Text(LocalizedStringKey("filepreview.cannot_preview.description"))
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            VStack(spacing: 8) {
                detailRow(
                    label: NSLocalizedString("filepreview.detail.name", comment: ""),
                    value: fileURL.lastPathComponent
                )
                detailRow(
                    label: NSLocalizedString("filepreview.detail.size", comment: ""),
                    value: FilePreviewHelper.formattedFileSize(at: fileURL)
                )
                detailRow(
                    label: NSLocalizedString("filepreview.detail.type", comment: ""),
                    value: FilePreviewHelper.fileTypeDescription(for: fileURL)
                )
            }
            .padding()
            .background(Color.appSecondaryBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 24)

            HStack(spacing: 12) {
                #if os(iOS)
                Button {
                    showingOpenIn = true
                } label: {
                    Label(LocalizedStringKey("filepreview.open_in"), systemImage: "square.and.arrow.up")
                        .frame(minHeight: 44) // minimum touch target
                }
                .buttonStyle(.borderedProminent)
                #endif
                Button {
                    isPresented = false
                } label: {
                    Text(LocalizedStringKey("common.close"))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(NSLocalizedString("common.close", comment: ""))
            }
            .padding(.top, 8)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.appBackground)
        // F.5: `.combine` merges all children into a single
        // accessibility element, which on iOS 15/16 reliably hides
        // the inner "Open In…" and "Close" buttons from VoiceOver
        // (they get folded into the parent label and are no longer
        // individually actionable). `.contain` keeps the parent as a
        // grouping element while leaving the buttons focusable.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(NSLocalizedString("filepreview.cannot_preview.title", comment: ""))
    }

    private func detailRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

#if os(iOS)
/// `UIDocumentInteractionController` wrapped for SwiftUI. Presents
/// the "Open In…" menu so the user can hand the file off to another
/// app that does support its type.
///
/// iOS-only — `UIDocumentInteractionController` is unavailable on
/// tvOS.
///
/// F.2: Three bugs fixed here:
///   1. **Retention.** `UIDocumentInteractionController` is a
///      "you create, you retain" API — Apple's documentation
///      explicitly states the controller is not retained by the
///      system. The previous implementation created it as a local
///      variable in `updateUIViewController`, so it was released the
///      moment the function returned, causing the menu to either
///      never appear or flash and disappear. The controller is now
///      stored on the Coordinator.
///   2. **Double-present.** `updateUIViewController` can fire many
///      times per SwiftUI re-render. Each previous call created a
///      fresh controller and called `presentOpenInMenu`, stacking
///      menus and printing UIKit warnings. We now guard with a
///      `controller == nil` check so presentation happens at most
///      once per sheet.
///   3. **Dismiss sync.** When the user dismissed the Open In menu
///      (by selecting an app, tapping outside, or swiping down), the
///      `UIDocumentInteractionController` dismissed itself but the
///      SwiftUI sheet hosting `OpenInShareSheet` stayed on screen
///      showing an empty host view controller. The delegate callback
///      now flips the `isPresented` binding to `false`, dismissing
///      the SwiftUI sheet.
private struct OpenInShareSheet: UIViewControllerRepresentable {
    let url: URL
    @Binding var isPresented: Bool

    func makeUIViewController(context: Context) -> UIViewController {
        let host = UIViewController()
        return host
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        // Guard: only present once. SwiftUI may call
        // `updateUIViewController` multiple times for the same
        // presentation; without this guard each call would stack a
        // new menu on top of the previous one.
        guard context.coordinator.controller == nil else { return }
        let controller = UIDocumentInteractionController(url: url)
        controller.delegate = context.coordinator
        // Retain via the Coordinator — the system does NOT retain
        // UIDocumentInteractionController, and a local variable
        // would be released at the end of this function.
        context.coordinator.controller = controller
        // Present the Open In menu anchored to the bottom-center of
        // the host view. The host view fills the sheet, so this
        // appears as a popover from the middle of the screen on iPad
        // and a full-screen sheet on iPhone.
        controller.presentOpenInMenu(from: uiViewController.view.bounds, in: uiViewController.view, animated: true)
    }

    func makeCoordinator() -> Coordinator { Coordinator(isPresented: $isPresented) }

    final class Coordinator: NSObject, UIDocumentInteractionControllerDelegate {
        let isPresented: Binding<Bool>
        var controller: UIDocumentInteractionController?

        init(isPresented: Binding<Bool>) {
            self.isPresented = isPresented
        }

        func documentInteractionControllerDidDismissOpenInMenu(_ controller: UIDocumentInteractionController) {
            // F.2: Dismiss the SwiftUI sheet that hosts us. Without
            // this, the user dismissed the Open In menu and was left
            // staring at an empty host view controller with no way
            // to close it short of swiping the sheet down.
            self.controller = nil
            isPresented.wrappedValue = false
        }

        // Some iOS versions route through the "options menu" delegate
        // callback instead of the "open in" one (the distinction
        // depends on whether the system found any app that can open
        // the file). Cover both paths so the sheet is always
        // dismissed when the user leaves the menu.
        func documentInteractionControllerDidDismissOptionsMenu(_ controller: UIDocumentInteractionController) {
            self.controller = nil
            isPresented.wrappedValue = false
        }
    }
}
#endif

/// Wraps `QLPreviewController` for SwiftUI.
///
/// `QLPreviewController` needs a navigation context to display its
/// built-in Done button correctly. We present it as a full-screen
/// cover inside the representable, and dismiss via the binding when
/// the user taps Done.
///
/// F.3: The Coordinator now also conforms to `QLPreviewControllerDelegate`
/// and implements `previewControllerDidDismiss(_:)`. Without this, the
/// system Done button dismissed the QL controller but left the SwiftUI
/// sheet's `isPresented` binding stuck at `true`, so the host sheet
/// stayed on screen showing an empty view.
@available(iOS 14.0, tvOS 14.0, *)
private struct FileQuickLookController: UIViewControllerRepresentable {
    let fileURL: URL
    @Binding var isPresented: Bool

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        // F.3: Wire the delegate so `previewControllerDidDismiss(_:)`
        // fires when the user taps the system Done button. Without
        // this, the binding stays `true` and the SwiftUI sheet never
        // dismisses.
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {
        // No dynamic updates needed — the file URL is fixed for the
        // lifetime of this view.
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(fileURL: fileURL, isPresented: $isPresented)
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource, QLPreviewControllerDelegate {
        let fileURL: URL
        let isPresented: Binding<Bool>

        init(fileURL: URL, isPresented: Binding<Bool>) {
            self.fileURL = fileURL
            self.isPresented = isPresented
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            // `URL` conforms to `QLPreviewItem`. The `previewItemURL` is
            // the file to display; `previewItemTitle` defaults to the
            // filename which is the desired behaviour.
            return fileURL as NSURL
        }

        // F.3: Sync the SwiftUI binding when the user dismisses the
        // QL controller via the system Done button (or swipe-down on
        // iPhone). Without this, the SwiftUI sheet that hosts the
        // representable stays on screen showing an empty view, and
        // `viewModel.previewItem` never gets cleared.
        func previewControllerDidDismiss(_ controller: QLPreviewController) {
            isPresented.wrappedValue = false
        }
    }
}
#endif

#if os(macOS)
/// On macOS we open the file in the default system application (Preview
/// for PDF/images, TextEdit for text, etc.) and immediately dismiss
/// the SwiftUI sheet, since there's nothing to show inside the sheet
/// itself.
private struct FilePreviewMacView: View {
    let fileURL: URL
    @Binding var isPresented: Bool
    // F.4: Guard against `onAppear` firing multiple times (which
    // SwiftUI can do on focus changes, parent state churn, or
    // safe-area updates). Without this, each re-fire would launch a
    // second copy of the file in the default app.
    @State private var didOpen = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 48))
                .foregroundColor(.accentColor)
                .accessibilityHidden(true)
            Text(String(format: NSLocalizedString("filepreview.opening_format", comment: ""), fileURL.lastPathComponent))
                .font(.headline)
            Text(LocalizedStringKey("filepreview.opened_default"))
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button(LocalizedStringKey("common.close")) { isPresented = false }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel(NSLocalizedString("common.close", comment: ""))
        }
        .padding(40)
        .frame(maxWidth: 360)
        .onAppear {
            // F.4: Only open the file once per sheet presentation.
            guard !didOpen else { return }
            didOpen = true
            NSWorkspace.shared.open(fileURL)
        }
    }
}
#endif

// MARK: - FilePreviewHelper

/// Pure helpers used by `FilePreviewBodyView` and the fallback UI.
/// Kept `nonisolated` so they can be unit-tested directly without a
/// SwiftUI context.
enum FilePreviewHelper {

    /// Returns `true` when QuickLook can render a useful preview for
    /// the file at the given URL.
    ///
    /// `QLPreviewController.canPreview(_:)` was deprecated in iOS 18
    /// and behaves inconsistently across SDK versions (it returns
    /// `true` for some types it then fails to render, and `false` for
    /// some it can render). We therefore rely on a conservative
    /// extension-based allow-list curated to the file types the
    /// Synapse chat actually exchanges. Types not on the list fall
    /// through to the fallback UI, which always offers an "Open In…"
    /// escape hatch, so the user is never stuck looking at a blank
    /// controller.
    static func canPreview(fileURL: URL) -> Bool {
        canPreviewUTType(fileURL: fileURL)
    }

    /// F.6: Computes the initial value for `FilePreviewBodyView`'s
    /// `canPreview` @State. Extracted as a named static function (and
    /// a thin wrapper around `canPreview(fileURL:)`) so the init
    /// logic is unit-testable without instantiating the SwiftUI view
    /// — the test pins the contract that `FilePreviewBodyView.init`
    /// must call this function (rather than hardcoding `true` and
    /// correcting in `.onAppear`, which is the bug being fixed).
    static func initialCanPreviewState(fileURL: URL) -> Bool {
        canPreview(fileURL: fileURL)
    }

    /// Heuristic that checks the file's `UTType` against a curated
    /// allow-list of types QuickLook is known to render well.
    ///
    /// `QLPreviewController.canPreview(_:)` was deprecated in iOS 18
    /// and behaves inconsistently across SDK versions. This heuristic
    /// is intentionally conservative — types not on the list fall
    /// through to the fallback UI, which always offers an "Open In…"
    /// escape hatch, so the user is never stuck.
    static func canPreviewUTType(fileURL: URL) -> Bool {
        #if canImport(UniformTypeIdentifiers)
        let ext = fileURL.pathExtension.lowercased()
        guard !ext.isEmpty else { return false }
        // Curated allow-list of file extensions QuickLook handles
        // well on iOS. This is NOT exhaustive — it's the common set
        // the Synapse chat actually exchanges (documents, images,
        // audio, video, plain text, source code).
        let previewable: Set<String> = [
            // Documents
            "pdf", "rtf", "rtfd", "doc", "docx", "xls", "xlsx",
            "ppt", "pptx", "pages", "numbers", "key",
            // Images
            "png", "jpg", "jpeg", "heic", "heif", "gif", "tiff",
            "tif", "bmp", "webp", "svg", "ico",
            // Audio
            "mp3", "m4a", "wav", "aac", "aiff", "caf",
            // Video
            "mp4", "mov", "m4v", "avi", "mpeg", "mpg",
            // Text / code
            "txt", "md", "markdown", "json", "xml", "yaml", "yml",
            "html", "htm", "css", "js", "ts", "swift", "py", "rb",
            "go", "rs", "java", "c", "h", "cpp", "hpp", "cs", "php",
            "sh", "bash", "zsh", "sql", "csv", "tsv", "log", "ini",
            "toml", "plist", "cert", "cer", "crt", "pem"
        ]
        return previewable.contains(ext)
        #else
        return false
        #endif
    }

    /// Returns a human-readable file size string (e.g. "1.2 MB") for
    /// the file at the given URL, or "—" if the size can't be read.
    ///
    /// F.7: `allowedUnits` now includes `.useBytes`. Previously the
    /// formatter was restricted to KB/MB/GB, which meant files
    /// smaller than 1 KB rendered as "0 KB" — technically correct
    /// (rounded down) but misleading, especially in the fallback UI
    /// where the size row is the user's only signal that the file
    /// actually exists and is non-empty. With `.useBytes` included,
    /// `ByteCountFormatter` picks the most appropriate unit for any
    /// file size: 500 bytes → "500 bytes", 1.5 KB → "1.5 KB",
    /// 1 MB → "1 MB". This doesn't change the formatting of larger
    /// files (the formatter still prefers KB/MB/GB when appropriate).
    static func formattedFileSize(at url: URL) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        formatter.countStyle = .file

        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            if let size = attrs[.size] as? NSNumber {
                return formatter.string(fromByteCount: size.int64Value)
            }
        } catch {
            // Fall through to "—".
        }
        return "—"
    }

    /// Returns a friendly description of the file's type for display
    /// in the fallback UI (e.g. "ZIP Archive", "PNG image",
    /// "Unknown").
    static func fileTypeDescription(for url: URL) -> String {
        let ext = url.pathExtension.uppercased()
        guard !ext.isEmpty else {
            return NSLocalizedString("filepreview.type.unknown", comment: "")
        }
        // Look up a localized description if we have one; otherwise
        // fall back to the uppercase extension itself.
        let key = "filepreview.type.\(ext.lowercased())"
        let localized = NSLocalizedString(key, comment: "")
        // NSLocalizedString returns the key verbatim when no
        // translation exists — detect that and substitute a generic
        // "FILE file" pattern so the UI always reads naturally.
        if localized == key {
            return String(format: NSLocalizedString("filepreview.type.generic_format", comment: ""), ext)
        }
        return localized
    }
}
