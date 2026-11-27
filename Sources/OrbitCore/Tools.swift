import Foundation

public struct ConversionError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Finds external tools. Apps launched from Finder get a minimal PATH, so
/// Homebrew directories are searched explicitly.
public enum Tools {
    private static let searchDirs = [
        "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
        "/Applications/LibreOffice.app/Contents/MacOS",
        NSHomeDirectory() + "/Applications/LibreOffice.app/Contents/MacOS",
    ]

    private static let cache = NSCache<NSString, NSString>()
    private static let missing = "∅" as NSString

    public static func find(_ name: String) -> String? {
        if let hit = cache.object(forKey: name as NSString) {
            return hit == missing ? nil : hit as String
        }
        var dirs = searchDirs
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            dirs += path.split(separator: ":").map(String.init)
        }
        let found = dirs.lazy.map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
        cache.setObject((found as NSString?) ?? missing, forKey: name as NSString)
        return found
    }

    public static var ffmpeg: String? { find("ffmpeg") }
    public static var cwebp: String? { find("cwebp") }
    public static var soffice: String? { find("soffice") }

    /// Runs a process; on failure throws the tail of stderr as the error.
    @discardableResult
    public static func run(_ launchPath: String, _ args: [String], cwd: URL? = nil,
                           onLine: ((String) -> Void)? = nil) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = cwd }
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        let job = ConversionJob.current
        try job?.register(p)
        defer { job?.unregister(p) }
        try p.run()
        // Drain stderr on another thread so a full pipe can't deadlock the process.
        var errData = Data()
        let errDone = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            errData = err.fileHandleForReading.readDataToEndOfFile()
            errDone.signal()
        }
        var outData = Data()
        if let onLine {
            var buffer = Data()
            while true {
                let chunk = out.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                outData.append(chunk)
                buffer.append(chunk)
                while let nl = buffer.firstIndex(of: 0x0A) {
                    onLine(String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self))
                    buffer.removeSubrange(buffer.startIndex...nl)
                }
            }
        } else {
            outData = out.fileHandleForReading.readDataToEndOfFile()
        }
        errDone.wait()
        p.waitUntilExit()
        if job?.isCancelled == true { throw ConversionError.cancelled }
        guard p.terminationStatus == 0 else {
            let msg = String(decoding: errData, as: UTF8.self)
                .split(separator: "\n").suffix(3).joined(separator: "\n")
            throw ConversionError("\((launchPath as NSString).lastPathComponent) failed: \(msg)")
        }
        return String(decoding: outData, as: UTF8.self)
    }
}

public enum OutputNaming {
    /// Returns `dir/base.ext` if free, otherwise `base 2.ext`, `base 3.ext`…
    public static func unique(dir: URL, base: String, ext: String) -> URL {
        let fm = FileManager.default
        var candidate = dir.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }

    public static func next(to input: URL, ext: String, suffix: String = "") -> URL {
        unique(dir: input.deletingLastPathComponent(),
               base: input.deletingPathExtension().lastPathComponent + suffix,
               ext: ext)
    }

    public static func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("orbit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

/// A running conversion that can be cancelled and can report fine-grained progress.
/// It travels to the backends as a task-local, so no signatures need to change.
public final class ConversionJob: @unchecked Sendable {
    @TaskLocal public static var current: ConversionJob?
    @TaskLocal static var currentFile: URL?

    private let lock = NSLock()
    private var processes: [ObjectIdentifier: Process] = [:]
    private var cancelled = false
    /// Called with (file, 0…1) by backends that know their own progress (ffmpeg).
    var onFileProgress: ((URL, Double) -> Void)?

    public init() {}

    public var isCancelled: Bool { lock.withLock { cancelled } }

    public func cancel() {
        let running: [Process] = lock.withLock {
            cancelled = true
            return Array(processes.values)
        }
        running.forEach { $0.terminate() }
    }

    func register(_ p: Process) throws {
        try lock.withLock {
            if cancelled { throw ConversionError.cancelled }
            processes[ObjectIdentifier(p)] = p
        }
    }

    func unregister(_ p: Process) { lock.withLock { processes[ObjectIdentifier(p)] = nil } }

    static func reportProgress(_ fraction: Double) {
        guard let job = current, let file = currentFile else { return }
        job.onFileProgress?(file, min(max(fraction, 0), 1))
    }
}

extension ConversionError {
    public static let cancelled = ConversionError("Cancelled")
    public var isCancellation: Bool { message == ConversionError.cancelled.message }
}
