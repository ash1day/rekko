import AVFoundation
import Foundation

// Turns a finished session's segment files into the recording the user sees,
// joined and re-muxed into one MP4 without re-encoding. When that fails the
// parts stay on disk, so no footage is lost.
enum SessionFinalizer {
    static func finalize(
        _ session: FinishedSession,
        join: (_ parts: [URL], _ output: URL) async throws -> Void = Concatenator.concat
    ) async -> FinalizeResult {
        let fm = FileManager.default
        let final = session.originalURL
        // A segment that never got a frame leaves no file behind.
        let written = session.parts.filter { fm.fileExists(atPath: $0.path) }
        guard !written.isEmpty else { return .nothingRecorded }
        var parts: [URL] = []
        for part in written {
            if await isPlayable(part) {
                parts.append(part)
            } else {
                AppLogger.error("finalize: left out a part that does not play: \(part.path)")
            }
        }
        guard !parts.isEmpty else {
            return .failed("no segment of \(final.lastPathComponent) plays; kept \(written.map(\.path))")
        }
        // Written under a hidden name first, so that a file already at the
        // final name is replaced only by a join that worked.
        let joining = final.deletingLastPathComponent().appendingPathComponent(".\(final.lastPathComponent).joining.mp4")
        do {
            try? fm.removeItem(at: joining)
            // Even one part goes through the passthrough export: it re-muxes the
            // QuickTime segment into an MP4 without re-encoding.
            try await join(parts, joining)
            if fm.fileExists(atPath: final.path) {
                try fm.removeItem(at: final)
            }
            try fm.moveItem(at: joining, to: final)
            for part in parts { try? fm.removeItem(at: part) }
            return .saved(final)
        } catch {
            try? fm.removeItem(at: joining)
            return .failed("\(error.localizedDescription); kept \(parts.map(\.path))")
        }
    }

    // A segment whose writer never finished has no movie header and cannot
    // be read at all; one that finished has a video track with some length.
    static func isPlayable(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration), duration.seconds > 0,
              let tracks = try? await asset.loadTracks(withMediaType: .video)
        else { return false }
        return !tracks.isEmpty
    }
}
