import Foundation

/// An item in the "New file" ring: a built-in template or a file from the user's templates folder.
public struct FileTemplate: Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let ext: String
    /// For user templates, the file to copy.
    public let source: URL?

    public static let builtIns: [FileTemplate] = [
        FileTemplate(id: "txt", title: "TXT", subtitle: "Text", ext: "txt", source: nil),
        FileTemplate(id: "md", title: "Markdown", subtitle: nil, ext: "md", source: nil),
        FileTemplate(id: "docx", title: "Word", subtitle: "DOCX", ext: "docx", source: nil),
        FileTemplate(id: "xlsx", title: "Excel", subtitle: "XLSX", ext: "xlsx", source: nil),
        FileTemplate(id: "rtf", title: "RTF", subtitle: "Rich text", ext: "rtf", source: nil),
        FileTemplate(id: "csv", title: "CSV", subtitle: nil, ext: "csv", source: nil),
        FileTemplate(id: "html", title: "HTML", subtitle: nil, ext: "html", source: nil),
        FileTemplate(id: "json", title: "JSON", subtitle: nil, ext: "json", source: nil),
        FileTemplate(id: "odt", title: "ODT", subtitle: "Document", ext: "odt", source: nil),
        FileTemplate(id: "sh", title: "Script", subtitle: ".sh", ext: "sh", source: nil),
        FileTemplate(id: "py", title: "Python", subtitle: ".py", ext: "py", source: nil),
        FileTemplate(id: "folder", title: "Folder", subtitle: nil, ext: "", source: nil),
    ]

    public static let defaultEnabled = ["txt", "md", "docx", "xlsx", "rtf", "csv", "html", "folder"]

    public static var userTemplatesDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Orbit/Templates", isDirectory: true)
    }

    /// Every file placed in the templates folder shows up as its own ring item.
    public static func userTemplates() -> [FileTemplate] {
        let dir = userTemplatesDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil,
                                                                   options: [.skipsHiddenFiles])) ?? []
        return items.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { url in
                let name = url.deletingPathExtension().lastPathComponent
                return FileTemplate(id: "user:" + url.lastPathComponent, title: name,
                                    subtitle: url.pathExtension.isEmpty ? nil : url.pathExtension.uppercased(),
                                    ext: url.pathExtension, source: url)
            }
    }
}

public enum FileCreator {
    static let baseName = "Untitled"

    /// Creates a new file from a template in `dir` and returns its path.
    public static func create(_ t: FileTemplate, in dir: URL) throws -> URL {
        let fm = FileManager.default
        if let src = t.source {
            let out = OutputNaming.unique(dir: dir, base: src.deletingPathExtension().lastPathComponent, ext: t.ext)
            try fm.copyItem(at: src, to: out)
            return out
        }
        if t.id == "folder" {
            var out = dir.appendingPathComponent("untitled folder")
            var n = 2
            while fm.fileExists(atPath: out.path) { out = dir.appendingPathComponent("untitled folder \(n)"); n += 1 }
            try fm.createDirectory(at: out, withIntermediateDirectories: false)
            return out
        }

        let out = OutputNaming.unique(dir: dir, base: baseName, ext: t.ext)
        try writeContent(t.id, to: out)
        return out
    }

    /// Creates a file with the name the user typed: "asd.php", "notes.txt", "report.docx", "README",
    /// or a folder if it ends with "/". Known extensions get valid empty content.
    public static func create(named raw: String, in dir: URL) throws -> URL {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let isFolder = name.hasSuffix("/")
        while name.hasSuffix("/") { name.removeLast() }
        name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != ".", name != ".." else { throw ConversionError("Type a name") }
        guard !name.contains("/"), !name.contains(":") else { throw ConversionError("The name can't contain / or :") }
        guard name.utf8.count <= 255 else { throw ConversionError("The name is too long") }

        let fm = FileManager.default
        let out = dir.appendingPathComponent(name, isDirectory: isFolder)
        guard !fm.fileExists(atPath: out.path) else { throw ConversionError("\(name) already exists") }
        if isFolder {
            try fm.createDirectory(at: out, withIntermediateDirectories: false)
            return out
        }
        let ext = out.pathExtension.lowercased()
        let known = FileTemplate.builtIns.first { $0.ext == ext && $0.id != "folder" }?.id
        try writeContent(known ?? ext, to: out)
        return out
    }

    static func writeContent(_ kind: String, to out: URL) throws {
        let fm = FileManager.default
        switch kind {
        case "docx", "odt":
            let tmp = try OutputNaming.tempDir()
            defer { try? fm.removeItem(at: tmp) }
            let txt = tmp.appendingPathComponent("blank.txt")
            try " ".write(to: txt, atomically: true, encoding: .utf8)
            try Tools.run("/usr/bin/textutil", ["-convert", out.pathExtension.lowercased(), "-output", out.path, txt.path])
        case "xlsx":
            try XLSX.write(rows: [], to: out)
        case "rtf":
            try #"{\rtf1\ansi\ansicpg1252\cocoartf2822{\fonttbl\f0\fswiss Helvetica;}\f0\fs24 }"#
                .write(to: out, atomically: true, encoding: .utf8)
        case "html":
            try """
            <!doctype html>
            <html lang="en">
            <head>
              <meta charset="utf-8">
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <title>Untitled</title>
            </head>
            <body>

            </body>
            </html>

            """.write(to: out, atomically: true, encoding: .utf8)
        case "json":
            try "{\n  \n}\n".write(to: out, atomically: true, encoding: .utf8)
        case "sh":
            try "#!/bin/zsh\nset -euo pipefail\n\n".write(to: out, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: out.path)
        case "php":
            try "<?php\n\n".write(to: out, atomically: true, encoding: .utf8)
        case "py":
            try "#!/usr/bin/env python3\n\n\ndef main():\n    pass\n\n\nif __name__ == \"__main__\":\n    main()\n"
                .write(to: out, atomically: true, encoding: .utf8)
        default: // txt, md, csv
            guard fm.createFile(atPath: out.path, contents: Data()) else {
                throw ConversionError("Couldn't create file: \(out.path)")
            }
        }
    }
}
