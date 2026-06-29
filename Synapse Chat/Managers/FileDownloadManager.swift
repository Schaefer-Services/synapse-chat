//
//  FileDownloadManager.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 26.06.26.
//
//  Downloads a `ChatFile` attachment from the backend and writes the
//  binary to a local file so it can be previewed (QuickLook / NSWorkspace).
//
//  - Uses `SynapseAPI.downloadFile(id:)` to fetch the raw bytes.
//  - Writes to `cachesDirectory/synapse-attachments/<filename>`.
//  - Handles filename collisions by appending a counter suffix
//    (e.g. "report.pdf" → "report (1).pdf") so re-downloading the same
//    file twice doesn't overwrite the first copy mid-preview.
//  - All methods are `@MainActor` because the caller (`ChatView`) drives
//    published UI state (`isDownloadingFile`, `error`) from the results.
//  - `api` is injectable so unit tests can attach a mock `URLSession`.
//

import Foundation

@MainActor
final class FileDownloadManager {

    private let api: SynapseAPI

    /// Subdirectory inside the caches directory where downloaded
    /// attachments are stored. Kept separate so it can be cleared
    /// independently of other cached data.
    nonisolated private static let subdirectoryName = "synapse-attachments"

    init(api: SynapseAPI = SynapseAPI()) {
        self.api = api
    }

    /// Downloads a file attachment and returns the local URL of the
    /// written file.
    ///
    /// - Parameter file: The `ChatFile` metadata (provides `id` and
    ///   `filename`).
    /// - Returns: Local file URL pointing into the caches subdirectory.
    /// - Throws: `SynapseAPIError` for network/auth/server failures, or
    ///   a generic `Error` for filesystem write failures.
    func downloadAndCache(_ file: ChatFile) async throws -> URL {
        let data = try await api.downloadFile(id: file.id)
        let targetDirectory = try ensureAttachmentsDirectory()
        // SECURITY (Review v2): Sanitise the server-supplied filename
        // before resolving it against the attachments directory. A
        // malicious or buggy backend could return a filename containing
        // directory separators (`/`) or parent-directory references
        // (`..`), and `URL.appendingPathComponent(_:)` does NOT strip
        // those — `../evil.txt` would escape the attachments directory
        // and overwrite app data (or, outside a sandbox, system files).
        // `sanitizedFilename(_:)` reduces the input to a single safe
        // path component; if that fails (e.g. the filename is `..`,
        // `.`, or empty) we fall back to a deterministic name derived
        // from the file id.
        let safeName = Self.sanitizedFilename(file.filename) ?? "attachment-\(file.id)"
        let targetURL = uniqueURL(for: safeName, in: targetDirectory)
        try data.write(to: targetURL, options: .atomic)
        return targetURL
    }

    /// Reduces a server-supplied filename to a single safe path
    /// component, defending against path traversal.
    ///
    /// `URL.appendingPathComponent(_:)` treats `..` and embedded `/`
    /// as path separators, so an untrusted filename like
    /// `"../../../etc/passwd"` or `"/etc/passwd"` would resolve OUTSIDE
    /// the attachments directory. `NSString.lastPathComponent` strips
    /// everything except the final component, defeating that attack.
    ///
    /// The result is rejected when it is empty, `.`, or `..` — those
    /// resolve to the directory itself or its parent and would either
    /// overwrite the directory entry or escape it. The caller falls
    /// back to a safe deterministic name in that case.
    ///
    /// On Apple platforms the POSIX `/` is the only path separator;
    /// `\` is a legal (if unusual) filename character and does not
    /// need to be stripped.
    nonisolated private static func sanitizedFilename(_ filename: String) -> String? {
        let lastComponent = (filename as NSString).lastPathComponent
        guard !lastComponent.isEmpty,
              lastComponent != ".",
              lastComponent != ".." else {
            return nil
        }
        return lastComponent
    }

    /// Returns the caches subdirectory, creating it if it doesn't exist.
    nonisolated private func ensureAttachmentsDirectory() throws -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = caches.appendingPathComponent(Self.subdirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Resolves a filename to a non-colliding URL inside `directory`.
    /// If "report.pdf" already exists, tries "report (1).pdf",
    /// "report (2).pdf", … until a free name is found.
    nonisolated private func uniqueURL(for filename: String, in directory: URL) -> URL {
        let proposed = directory.appendingPathComponent(filename)
        if !FileManager.default.fileExists(atPath: proposed.path) {
            return proposed
        }
        // Split into stem + extension for counter insertion.
        let stem = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var counter = 1
        while true {
            let nameWithCounter = ext.isEmpty
                ? "\(stem) (\(counter))"
                : "\(stem) (\(counter)).\(ext)"
            let candidate = directory.appendingPathComponent(nameWithCounter)
            if !FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            counter += 1
            // Safety valve — 10 000 collisions is effectively impossible
            // but prevents an infinite loop in a corrupted filesystem.
            if counter > 10_000 {
                return proposed
            }
        }
    }

    /// Clears all cached attachments. Safe to call at any time; files
    /// currently being previewed by QuickLook may be re-created on next
    /// download. Intended for a future "Clear cache" setting.
    nonisolated func clearCache() {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return
        }
        let dir = caches.appendingPathComponent(Self.subdirectoryName, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }
}
