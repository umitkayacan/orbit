import AVFoundation
import Foundation

enum MediaBackend {
    static let audioOnly: Set<String> = ["mp3", "m4a", "wav", "aiff", "flac", "ogg"]

    static func ext(for presetID: String) -> String {
        switch presetID {
        case "mp4-720": return "mp4"
        case "gif-anim": return "gif"
        default: return presetID
        }
    }

    static func ffmpegArgs(_ presetID: String) -> [String] {
        switch presetID {
        case "mp4": return ["-c:v", "libx264", "-preset", "medium", "-crf", "23", "-pix_fmt", "yuv420p",
                            "-c:a", "aac", "-b:a", "160k", "-movflags", "+faststart"]
        case "mp4-720": return ["-vf", "scale=-2:'min(720,ih)'", "-c:v", "libx264", "-preset", "medium", "-crf", "23",
                                "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart"]
        case "mov": return ["-c:v", "libx264", "-crf", "20", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k"]
        case "webm": return ["-c:v", "libvpx-vp9", "-crf", "32", "-b:v", "0", "-row-mt", "1", "-c:a", "libopus"]
        case "mkv": return ["-map", "0", "-c", "copy"]
        case "gif-anim": return ["-vf", "fps=12,scale='min(480,iw)':-1:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse",
                                 "-loop", "0"]
        case "mp3": return ["-vn", "-c:a", "libmp3lame", "-q:a", "2"]
        case "m4a": return ["-vn", "-c:a", "aac", "-b:a", "192k"]
        case "wav": return ["-vn", "-c:a", "pcm_s16le"]
        case "aiff": return ["-vn", "-c:a", "pcm_s16be"]
        case "flac": return ["-vn", "-c:a", "flac"]
        case "ogg": return ["-vn", "-c:a", "libvorbis", "-q:a", "5"]
        default: return []
        }
    }

    /// What macOS's own tools can do when ffmpeg is missing.
    static func nativeSupports(_ kind: FileKind, _ presetID: String) -> Bool {
        switch kind {
        case .audio: return ["m4a", "wav", "aiff", "flac"].contains(presetID)
        case .video: return ["mp4", "mov", "m4a"].contains(presetID)
        default: return false
        }
    }

    static func convert(_ input: URL, presetID: String, kind: FileKind) throws -> URL {
        let ext = ext(for: presetID)
        let same = input.pathExtension.lowercased() == ext
        let out = OutputNaming.next(to: input, ext: ext, suffix: same ? (presetID == "mp4-720" ? "-720p" : "-copy") : "")
        if let ffmpeg = Tools.ffmpeg {
            if audioOnly.contains(presetID), kind == .video, !hasAudio(input) {
                throw ConversionError("\(input.lastPathComponent) has no audio")
            }
            // Real progress: ffmpeg reports out_time_us, compared against the input duration.
            let duration = self.duration(input)
            do {
                try Tools.run(ffmpeg, ["-hide_banner", "-nostdin", "-loglevel", "error", "-nostats",
                                       "-progress", "pipe:1", "-y", "-i", input.path]
                    + ffmpegArgs(presetID) + [out.path]) { line in
                    guard let duration, duration > 0, line.hasPrefix("out_time_us="),
                          let us = Double(line.dropFirst("out_time_us=".count)) else { return }
                    ConversionJob.reportProgress(us / 1_000_000 / duration)
                }
            } catch {
                try? FileManager.default.removeItem(at: out) // don't leave a half-written file behind
                throw error
            }
            return out
        }
        if kind == .audio {
            let fmt: [String: [String]] = [
                "m4a": ["-f", "m4af", "-d", "aac"], "wav": ["-f", "WAVE", "-d", "LEI16"],
                "aiff": ["-f", "AIFF", "-d", "BEI16"], "flac": ["-f", "flac", "-d", "flac"],
            ]
            guard let a = fmt[presetID] else { throw ConversionError("\(presetID.uppercased()) needs ffmpeg (brew install ffmpeg)") }
            do { try Tools.run("/usr/bin/afconvert", a + [input.path, out.path]) } catch {
                try? FileManager.default.removeItem(at: out)
                throw error
            }
            return out
        }
        try exportWithAVFoundation(input, to: out, presetID: presetID)
        return out
    }

    static func duration(_ url: URL) -> Double? {
        guard let probe = Tools.find("ffprobe"),
              let out = try? Tools.run(probe, ["-v", "error", "-show_entries", "format=duration",
                                               "-of", "default=nw=1:nk=1", url.path]) else { return nil }
        return Double(out.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func hasAudio(_ url: URL) -> Bool {
        guard let probe = Tools.find("ffprobe"),
              let out = try? Tools.run(probe, ["-v", "error", "-select_streams", "a", "-show_entries",
                                               "stream=index", "-of", "csv=p=0", url.path]) else { return true }
        return !out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func exportWithAVFoundation(_ input: URL, to out: URL, presetID: String) throws {
        let asset = AVURLAsset(url: input)
        let (preset, type): (String, AVFileType) = switch presetID {
        case "mp4": (AVAssetExportPresetHighestQuality, .mp4)
        case "mov": (AVAssetExportPresetHighestQuality, .mov)
        case "m4a": (AVAssetExportPresetAppleM4A, .m4a)
        default: throw ConversionError("\(presetID.uppercased()) needs ffmpeg (brew install ffmpeg)")
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw ConversionError("Couldn't start the export")
        }
        session.outputURL = out
        session.outputFileType = type
        let done = DispatchSemaphore(value: 0)
        session.exportAsynchronously { done.signal() }
        done.wait()
        if session.status != .completed {
            throw ConversionError(session.error?.localizedDescription ?? "Export failed")
        }
    }
}

enum ArchiveBackend {
    static func zip(_ inputs: [URL]) throws -> URL {
        guard let first = inputs.first else { throw ConversionError("No files") }
        let out = inputs.count == 1
            ? OutputNaming.next(to: first, ext: "zip")
            : OutputNaming.unique(dir: first.deletingLastPathComponent(), base: "Archive", ext: "zip")
        for url in inputs {
            try Tools.run("/usr/bin/zip", ["-r", "-X", "-q", "-y", out.path, url.lastPathComponent,
                                           "-x", "*.DS_Store"], cwd: url.deletingLastPathComponent())
        }
        return out
    }
}
