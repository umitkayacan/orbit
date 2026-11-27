import Foundation
import OrbitCore

let usage = """
Usage:
  orbit convert <file...> --to <preset> [--progress]
                                           Convert files (output goes next to the original)
  orbit new <template|name> [folder]       Create a new file: docx, xlsx… or asd.php, notes.txt
  orbit presets [file...]                  List presets (only matching ones if files are given)
  orbit templates                          List new-file templates

Examples:
  orbit convert photo.heic --to jpg70
  orbit convert a.pdf b.pdf --to merge-pdf
  orbit new docx ~/Desktop
  orbit new index.php
"""

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data((msg + "\n").utf8))
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { print(usage); exit(0) }
args.removeFirst()

switch command {
case "convert":
    guard let i = args.firstIndex(of: "--to"), i + 1 < args.count else { fail("--to <preset> is required\n\n" + usage) }
    let presetID = args[i + 1]
    args.removeSubrange(i...(i + 1))
    guard let preset = PresetCatalog.preset(presetID) else { fail("Unknown preset: \(presetID) (see: orbit presets)") }
    let files = args.filter { $0 != "--progress" }.map { URL(fileURLWithPath: $0).standardizedFileURL }
    guard !files.isEmpty else { fail("No files given") }
    for f in files where !FileManager.default.fileExists(atPath: f.path) { fail("Not found: \(f.path)") }

    let showProgress = args.contains("--progress")
    let job = ConversionJob()
    // Ctrl-C cancels cleanly: running encoders are stopped and half-written outputs removed.
    signal(SIGINT, SIG_IGN)
    let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
    sigint.setEventHandler { job.cancel() }
    sigint.resume()

    let sem = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var result = ConversionResult()
    Task {
        result = await Converter.run(files, preset: preset, job: job) { p in
            if showProgress { FileHandle.standardError.write(Data(String(format: "\r%3d%%", Int(p * 100)).utf8)) }
        }
        sem.signal()
    }
    sem.wait()
    if showProgress { FileHandle.standardError.write(Data("\n".utf8)) }
    if result.cancelled { fail("Cancelled") }
    for o in result.outputs { print(o.path) }
    for f in result.failures { FileHandle.standardError.write(Data("✗ \(f.file.lastPathComponent): \(f.message)\n".utf8)) }
    exit(result.failures.isEmpty ? 0 : 1)

case "new":
    guard let id = args.first else { fail("Template or file name required (see: orbit templates)") }
    let dir = URL(fileURLWithPath: args.count > 1 ? args[1] : FileManager.default.currentDirectoryPath)
    let all = FileTemplate.builtIns + FileTemplate.userTemplates()
    do {
        if let t = all.first(where: { $0.id == id || $0.id == "user:" + id || $0.title.lowercased() == id.lowercased() }) {
            print(try FileCreator.create(t, in: dir).path)
        } else {
            print(try FileCreator.create(named: id, in: dir).path) // e.g. orbit new asd.php
        }
    } catch { fail(error.localizedDescription) }

case "presets":
    let files = args.map { URL(fileURLWithPath: $0) }
    for p in PresetCatalog.all {
        let ok = files.isEmpty || files.contains { Converter.supports(FileKind.of($0), p.id) }
        if ok { print(p.id.padding(toLength: 12, withPad: " ", startingAt: 0), p.title, p.subtitle ?? "") }
    }

case "templates":
    for t in FileTemplate.builtIns + FileTemplate.userTemplates() {
        print(t.id.padding(toLength: 24, withPad: " ", startingAt: 0), t.title)
    }

default:
    print(usage)
    exit(command == "help" || command == "-h" || command == "--help" ? 0 : 1)
}
