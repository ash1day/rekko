import AVFoundation
import CoreMedia
import Foundation

public enum ConcatenatorError: LocalizedError, CustomStringConvertible {
    case noParts
    case missingTrack(URL, String)
    case cannotCreateExporter
    case exportFailed(String)

    public var description: String {
        switch self {
        case .noParts: return "no parts to concatenate"
        case .missingTrack(let url, let kind):
            return "missing \(kind) track in \(url.lastPathComponent)"
        case .cannotCreateExporter: return "cannot create AVAssetExportSession (passthrough)"
        case .exportFailed(let reason): return "export failed: \(reason)"
        }
    }

    public var errorDescription: String? { description }
}

public enum Concatenator {
    // Passthrough-concat `parts` (in order) into `output`. Uses AVMutableComposition +
    // AVAssetExportPresetPassthrough so samples are copied without re-encoding. This
    // requires every part to share codec, dimensions, and audio format — the Recorder
    // enforces that by reusing LockedDimensions + the same encoder settings on each
    // segment within a session.
    public static func concat(parts: [URL], output: URL) async throws {
        guard !parts.isEmpty else { throw ConcatenatorError.noParts }

        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(
                  withMediaType: .video,
                  preferredTrackID: kCMPersistentTrackID_Invalid),
              let audioTrack = composition.addMutableTrack(
                  withMediaType: .audio,
                  preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ConcatenatorError.exportFailed("cannot add tracks to composition")
        }

        var cursor = CMTime.zero
        for part in parts {
            let asset = AVURLAsset(url: part)
            let duration = try await asset.load(.duration)
            guard duration.seconds > 0 else { continue }
            let range = CMTimeRange(start: .zero, duration: duration)

            guard let srcVideo = try await asset.loadTracks(withMediaType: .video).first else {
                throw ConcatenatorError.missingTrack(part, "video")
            }
            try videoTrack.insertTimeRange(range, of: srcVideo, at: cursor)

            // Audio is best-effort — a segment that dropped out before the audio session
            // started would have no audio track, but the video is still worth saving.
            if let srcAudio = try await asset.loadTracks(withMediaType: .audio).first {
                try audioTrack.insertTimeRange(range, of: srcAudio, at: cursor)
            }
            cursor = CMTimeAdd(cursor, duration)
        }

        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetPassthrough
        ) else {
            throw ConcatenatorError.cannotCreateExporter
        }

        if FileManager.default.fileExists(atPath: output.path) {
            try FileManager.default.removeItem(at: output)
        }

        do {
            try await exporter.export(to: output, as: .mp4)
        } catch {
            throw ConcatenatorError.exportFailed(error.localizedDescription)
        }
    }
}
