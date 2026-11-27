import Foundation

public struct ConversionResult: Sendable {
    public var outputs: [URL] = []
    public var failures: [(file: URL, message: String)] = []
    public var cancelled = false
    public init() {}
}

public enum Converter {
    private static let imageTargets = ["png", "jpg", "jpg70", "jpg100", "heic", "avif", "tiff", "bmp", "gif", "ico",
                                       "icns", "psd", "tga", "jp2", "webp"]

    /// Can this preset run on this machine for this kind of file?
    public static func supports(_ kind: FileKind, _ id: String) -> Bool {
        if id == "zip" || id == Preset.newFileID { return true }
        switch kind {
        case .image:
            if ["pdf", "single-pdf", "half", "gray"].contains(id) { return true }
            guard imageTargets.contains(id) else { return false }
            return ImageBackend.canWrite(JPEGPreset.ext(id))
        case .pdf:
            return ["png", "jpg", "jpg70", "jpg100", "tiff", "heic", "txt", "md", "docx", "doc", "rtf", "html", "odt",
                    "merge-pdf", "split-pdf"].contains(id)
        case .document:
            return ["pdf", "docx", "doc", "rtf", "odt", "html", "txt", "md"].contains(id)
        case .spreadsheet:
            guard ["csv", "xlsx", "pdf", "ods", "xls"].contains(id) else { return false }
            return !SpreadsheetBackend.needsOffice(id) || Tools.soffice != nil
        case .presentation:
            return ["pdf", "pptx", "odp"].contains(id) && Tools.soffice != nil
        case .video:
            let all = ["mp4", "mp4-720", "mov", "webm", "mkv", "gif-anim"] + MediaBackend.audioOnly
            guard all.contains(id) else { return false }
            return Tools.ffmpeg != nil || MediaBackend.nativeSupports(.video, id)
        case .audio:
            guard MediaBackend.audioOnly.contains(id) else { return false }
            return Tools.ffmpeg != nil || MediaBackend.nativeSupports(.audio, id)
        case .other:
            return false
        }
    }

    /// Presets that apply to at least one of the files (order preserved).
    public static func availablePresets(_ profile: Profile, for files: [URL]) -> [Preset] {
        let kinds = Set(files.map(FileKind.of))
        var list = profile.presets.filter { p in
            if p.id == "merge-pdf" && files.count < 2 { return false }
            if p.id == "single-pdf" && files.count < 2 { return false }
            return kinds.contains { supports($0, p.id) }
        }
        // "New file…" is present in every profile.
        if !list.contains(where: { $0.id == Preset.newFileID }), let nf = PresetCatalog.preset(Preset.newFileID) {
            list.append(nf)
        }
        while list.count > Profile.maxSlices, let i = list.lastIndex(where: { $0.id != Preset.newFileID }) {
            list.remove(at: i)
        }
        return list
    }

    /// Converts the files. `progress` is 0…1 and is called off the main thread.
    /// True when the backend reports real per-file progress (ffmpeg), so no estimate is needed.
    public static func hasRealProgress(_ files: [URL]) -> Bool {
        Tools.ffmpeg != nil && files.allSatisfy { [.video, .audio].contains(FileKind.of($0)) }
    }

    public static func run(_ files: [URL], preset: Preset, job: ConversionJob = ConversionJob(),
                           progress: @escaping @Sendable (Double) -> Void = { _ in }) async -> ConversionResult {
        // Overall progress = finished files + the fractions of files still running.
        let lock = NSLock()
        var inFlight: [URL: Double] = [:]
        var finished = 0
        let total = Double(max(files.count, 1))
        func report() {
            let value = lock.withLock { (Double(finished) + inFlight.values.reduce(0, +)) / total }
            progress(min(value, 1))
        }
        job.onFileProgress = { file, f in
            lock.withLock { inFlight[file] = f }
            report()
        }
        return await Task.detached(priority: .userInitiated) {
          await ConversionJob.$current.withValue(job) {
            var result = ConversionResult()
            progress(0)
            if preset.isBatch {
                do {
                    let out: URL
                    switch preset.id {
                    case "merge-pdf": out = try PDFBackend.merge(files.filter { FileKind.of($0) == .pdf })
                    case "single-pdf": out = try ImageBackend.singlePDF(files.filter { FileKind.of($0) == .image })
                    default: out = try ArchiveBackend.zip(files)
                    }
                    result.outputs.append(out)
                } catch {
                    result.failures.append((files.first!, error.localizedDescription))
                }
                progress(1)
                return result
            }

            // Process independent files in parallel. Video/audio encoders already use every core,
            // so run at most two of those at once to keep the Mac responsive.
            let heavy = files.contains { [.video, .audio].contains(FileKind.of($0)) }
            let limit = heavy ? 2 : max(2, min(ProcessInfo.processInfo.activeProcessorCount, 6))
            await withTaskGroup(of: (URL, Result<[URL], Error>).self) { group in
                var iterator = files.makeIterator()
                func addNext() -> Bool {
                    guard !job.isCancelled, let file = iterator.next() else { return false }
                    group.addTask {
                        (file, Result { try ConversionJob.$currentFile.withValue(file) {
                            try convertOne(file, presetID: preset.id)
                        } })
                    }
                    return true
                }
                for _ in 0..<limit { if !addNext() { break } }
                for await (file, r) in group {
                    switch r {
                    case .success(let urls): result.outputs += urls
                    case .failure(let e): result.failures.append((file, e.localizedDescription))
                    }
                    lock.withLock { inFlight[file] = nil; finished += 1 }
                    report()
                    _ = addNext()
                }
            }
            if job.isCancelled { result.cancelled = true }
            return result
          }
        }.value
    }

    public static func convertOne(_ file: URL, presetID: String) throws -> [URL] {
        let kind = FileKind.of(file)
        guard supports(kind, presetID) else {
            let name = PresetCatalog.preset(presetID)?.title ?? presetID
            throw ConversionError("\(file.lastPathComponent) → \(name) is not supported")
        }
        switch kind {
        case .image: return [try ImageBackend.convert(file, presetID: presetID)]
        case .pdf: return try PDFBackend.convert(file, presetID: presetID)
        case .document: return [try DocumentBackend.convert(file, presetID: presetID)]
        case .spreadsheet: return [try SpreadsheetBackend.convert(file, presetID: presetID)]
        case .presentation: return [try OfficeBackend.convert(file, to: presetID)]
        case .video, .audio: return [try MediaBackend.convert(file, presetID: presetID, kind: kind)]
        case .other: throw ConversionError("Unsupported file")
        }
    }
}
