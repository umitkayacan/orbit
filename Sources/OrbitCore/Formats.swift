import Foundation

/// Rough kind of a file. The converter picks its engine from this.
public enum FileKind: String, Codable, CaseIterable, Sendable {
    case image, pdf, document, spreadsheet, presentation, video, audio, other

    public static func of(_ url: URL) -> FileKind { of(ext: url.pathExtension) }

    public static func of(ext raw: String) -> FileKind {
        let ext = raw.lowercased()
        switch ext {
        case "jpg", "jpeg", "jpe", "jfif", "png", "heic", "heif", "webp", "tif", "tiff", "bmp",
             "gif", "avif", "ico", "icns", "psd", "tga", "jp2", "exr", "dds", "ktx":
            return .image
        case "pdf":
            return .pdf
        case "docx", "doc", "rtf", "rtfd", "odt", "txt", "text", "html", "htm", "md", "markdown",
             "webarchive", "wordml":
            return .document
        case "xlsx", "xls", "ods", "csv", "tsv", "numbers":
            return .spreadsheet
        case "pptx", "ppt", "odp", "key":
            return .presentation
        case "mp4", "mov", "m4v", "mkv", "webm", "avi", "wmv", "flv", "mpg", "mpeg", "3gp":
            return .video
        case "mp3", "m4a", "wav", "aiff", "aif", "flac", "ogg", "oga", "aac", "caf", "opus", "wma":
            return .audio
        default:
            return .other
        }
    }
}

/// A single option shown in the ring. `id` is also the command the converter understands.
public struct Preset: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    /// Is this a batch preset (all files into a single output)?
    public let isBatch: Bool

    public init(_ id: String, _ title: String, _ subtitle: String? = nil, batch: Bool = false) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.isBatch = batch
    }
}

extension Preset {
    /// Not a conversion: creates a new file with a typed name in the dropped file's folder.
    public static let newFileID = "new-file"
}

public enum PresetCatalog {
    public static let all: [Preset] = [
        // Images
        Preset("png", "PNG"),
        Preset("jpg", "JPG", "90%"),
        Preset("jpg70", "JPG", "70%"),
        Preset("jpg100", "JPG", "100%"),
        Preset("webp", "WEBP"),
        Preset("heic", "HEIC"),
        Preset("avif", "AVIF"),
        Preset("tiff", "TIFF"),
        Preset("bmp", "BMP"),
        Preset("gif", "GIF"),
        Preset("ico", "ICO"),
        Preset("icns", "ICNS"),
        Preset("psd", "PSD"),
        Preset("tga", "TGA"),
        Preset("jp2", "JPEG 2000"),
        Preset("half", "Half size", "Same format"),
        Preset("gray", "Grayscale", "Same format"),
        Preset("single-pdf", "One PDF", "All in one", batch: true),
        // PDF / documents
        Preset("pdf", "PDF"),
        Preset("merge-pdf", "Merge PDF", batch: true),
        Preset("split-pdf", "Split PDF", "Page by page"),
        Preset("docx", "DOCX"),
        Preset("doc", "DOC"),
        Preset("rtf", "RTF"),
        Preset("odt", "ODT"),
        Preset("txt", "TXT"),
        Preset("md", "Markdown"),
        Preset("html", "HTML"),
        // Spreadsheets / presentations
        Preset("xlsx", "XLSX"),
        Preset("xls", "XLS"),
        Preset("csv", "CSV"),
        Preset("ods", "ODS"),
        Preset("pptx", "PPTX"),
        Preset("odp", "ODP"),
        // Video / audio
        Preset("mp4", "MP4"),
        Preset("mp4-720", "MP4", "720p"),
        Preset("mov", "MOV"),
        Preset("webm", "WEBM"),
        Preset("mkv", "MKV"),
        Preset("gif-anim", "GIF", "Animated"),
        Preset("mp3", "MP3"),
        Preset("m4a", "M4A"),
        Preset("wav", "WAV"),
        Preset("aiff", "AIFF"),
        Preset("flac", "FLAC"),
        Preset("ogg", "OGG"),
        // General
        Preset("zip", "ZIP", "Archive", batch: true),
        Preset(Preset.newFileID, "New file…", "Type a name", batch: true),
    ]

    private static let byID: [String: Preset] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    public static func preset(_ id: String) -> Preset? { byID[id] }
}

/// A profile decides which presets the ring shows for a group of files.
public struct Profile: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var extensions: [String]
    public var presetIDs: [String]
    /// Used when files of different kinds are dragged together.
    public var isMixed: Bool = false
    /// For files that match no other profile.
    public var isFallback: Bool = false

    public init(id: String, name: String, extensions: [String], presetIDs: [String],
                isMixed: Bool = false, isFallback: Bool = false) {
        self.id = id
        self.name = name
        self.extensions = extensions
        self.presetIDs = presetIDs
        self.isMixed = isMixed
        self.isFallback = isFallback
    }

    public var presets: [Preset] { presetIDs.compactMap(PresetCatalog.preset) }

    public static let maxSlices = 12

    public static let defaults: [Profile] = [
        Profile(id: "images", name: "Images",
                extensions: ["png", "jpg", "jpeg", "jpe", "jfif", "heic", "heif", "webp", "tif", "tiff",
                             "bmp", "gif", "avif", "ico", "icns", "psd", "tga", "jp2"],
                presetIDs: ["png", "jpg70", "jpg100", "webp", "pdf", "tiff", "ico", "heic", "half", Preset.newFileID]),
        Profile(id: "pdf", name: "PDF", extensions: ["pdf"],
                presetIDs: ["png", "jpg", "txt", "docx", "merge-pdf", "split-pdf", Preset.newFileID]),
        Profile(id: "documents", name: "Documents",
                extensions: ["docx", "doc", "rtf", "rtfd", "odt", "txt", "text", "html", "htm", "md",
                             "markdown", "webarchive", "wordml"],
                presetIDs: ["pdf", "docx", "rtf", "txt", "html", "odt", "md", Preset.newFileID]),
        Profile(id: "spreadsheets", name: "Spreadsheets",
                extensions: ["xlsx", "xls", "ods", "csv", "tsv", "numbers"],
                presetIDs: ["xlsx", "csv", "pdf", "ods", Preset.newFileID]),
        Profile(id: "presentations", name: "Presentations",
                extensions: ["pptx", "ppt", "odp", "key"],
                presetIDs: ["pdf", "pptx", "odp", Preset.newFileID]),
        Profile(id: "video", name: "Video",
                extensions: ["mp4", "mov", "m4v", "mkv", "webm", "avi", "wmv", "flv", "mpg", "mpeg", "3gp"],
                presetIDs: ["mp4", "mp4-720", "mov", "webm", "gif-anim", "mp3", "m4a", Preset.newFileID]),
        Profile(id: "audio", name: "Audio",
                extensions: ["mp3", "m4a", "wav", "aiff", "aif", "flac", "ogg", "oga", "aac", "caf", "opus", "wma"],
                presetIDs: ["mp3", "m4a", "wav", "flac", "aiff", "ogg", Preset.newFileID]),
        Profile(id: "mixed", name: "Mixed files", extensions: [],
                presetIDs: ["pdf", "zip", Preset.newFileID], isMixed: true),
        Profile(id: "other", name: "Other", extensions: [],
                presetIDs: ["zip", Preset.newFileID], isFallback: true),
    ]
}

/// Profile resolution: finds the right profile from the files' extensions.
public enum ProfileResolver {
    public static func profile(for files: [URL], in profiles: [Profile]) -> Profile {
        let mixed = profiles.first(where: \.isMixed) ?? Profile.defaults.first(where: \.isMixed)!
        let fallback = profiles.first(where: \.isFallback) ?? Profile.defaults.first(where: \.isFallback)!

        var matched: Profile?
        for file in files {
            let ext = file.pathExtension.lowercased()
            let p = profiles.first { !$0.isMixed && !$0.isFallback && $0.extensions.contains(ext) } ?? fallback
            if let m = matched, m.id != p.id { return mixed }
            matched = p
        }
        return matched ?? fallback
    }
}
