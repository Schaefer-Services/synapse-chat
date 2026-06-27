//
//  FilePreviewView.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 26.06.26.
//
//  SwiftUI bridge to the platform's native file-preview mechanism.
//
//  - iOS / tvOS: wraps `QLPreviewController` via `UIViewControllerRepresentable`.
//  - macOS: opens the file with the default system application via
//    `NSWorkspace.shared.open(_:)`. (QuickLook on macOS would require a
//    `QLPreviewPanel` which is single-window and conflicts with SwiftUI
//    lifecycle management; the system default viewer covers PDF, images,
//    text, etc. and is the idiomatic macOS behaviour.)
//
//  The view is presented as a SwiftUI sheet from `ChatView` after a
//  successful download.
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
        FileQuickLookController(fileURL: fileURL, isPresented: $isPresented)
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
        }
        .padding()
        #endif
    }
}

#if os(iOS) || os(tvOS)
/// Wraps `QLPreviewController` for SwiftUI.
///
/// `QLPreviewController` needs a navigation context to display its
/// built-in Done button correctly. We present it as a full-screen
/// cover inside the representable, and dismiss via the binding when
/// the user taps Done.
@available(iOS 14.0, tvOS 14.0, *)
private struct FileQuickLookController: UIViewControllerRepresentable {
    let fileURL: URL
    @Binding var isPresented: Bool

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        // On iPad, the Done button dismisses the controller; we observe
        // dismissal via the coordinator's binding update.
        return controller
    }

    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {
        // No dynamic updates needed — the file URL is fixed for the
        // lifetime of this view.
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(fileURL: fileURL, isPresented: $isPresented)
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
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

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 48))
                .foregroundColor(.accentColor)
            Text(String(format: NSLocalizedString("filepreview.opening_format", comment: ""), fileURL.lastPathComponent))
                .font(.headline)
            Text(LocalizedStringKey("filepreview.opened_default"))
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button(LocalizedStringKey("common.close")) { isPresented = false }
                .buttonStyle(.borderedProminent)
        }
        .padding(40)
        .frame(maxWidth: 360)
        .onAppear {
            NSWorkspace.shared.open(fileURL)
        }
    }
}
#endif
