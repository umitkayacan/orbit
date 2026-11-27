import AppKit
import Foundation
import PDFKit

// MARK: - PDF

enum PDFBackend {
    static func open(_ url: URL) throws -> PDFDocument {
        guard let doc = PDFDocument(url: url) else { throw ConversionError("Couldn't open PDF: \(url.lastPathComponent)") }
        if doc.isLocked { throw ConversionError("PDF is encrypted: \(url.lastPathComponent)") }
        return doc
    }

    /// Exports each page as a separate image (144 dpi).
    static func renderPages(_ input: URL, presetID: String) throws -> [URL] {
        guard let doc = CGPDFDocument(input as CFURL), doc.numberOfPages > 0 else {
            throw ConversionError("Couldn't open PDF: \(input.lastPathComponent)")
        }
        let ext = JPEGPreset.ext(presetID)
        let quality: Double? = JPEGPreset.quality(presetID) ?? (ext == "jpg" ? 0.9 : nil)
        let scale = 2.0
        var outputs: [URL] = []
        for i in 1...doc.numberOfPages {
            guard let page = doc.page(at: i) else { continue }
            let box = page.getBoxRect(.cropBox)
            let rotated = page.rotationAngle % 180 != 0
            let size = rotated ? CGSize(width: box.height, height: box.width) : box.size
            let w = Int(size.width * scale), h = Int(size.height * scale)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.scaleBy(x: scale, y: scale)
            ctx.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size),
                                                     rotate: 0, preserveAspectRatio: true))
            ctx.drawPDFPage(page)
            guard let img = ctx.makeImage() else { continue }
            let suffix = doc.numberOfPages > 1 ? "-\(i)" : ""
            let out = OutputNaming.next(to: input, ext: ext, suffix: suffix)
            try ImageBackend.write(img, to: out, ext: ext, quality: quality, dpi: 72 * scale)
            outputs.append(out)
        }
        return outputs
    }

    static func text(_ input: URL) throws -> String {
        try open(input).string ?? ""
    }

    static func merge(_ inputs: [URL]) throws -> URL {
        guard let first = inputs.first else { throw ConversionError("No files") }
        let merged = PDFDocument()
        for url in inputs {
            let doc = try open(url)
            for i in 0..<doc.pageCount {
                if let page = doc.page(at: i)?.copy() as? PDFPage { merged.insert(page, at: merged.pageCount) }
            }
        }
        let out = OutputNaming.unique(dir: first.deletingLastPathComponent(), base: "Merged", ext: "pdf")
        guard merged.write(to: out) else { throw ConversionError("Couldn't write PDF") }
        return out
    }

    static func split(_ input: URL) throws -> [URL] {
        let doc = try open(input)
        var outputs: [URL] = []
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i)?.copy() as? PDFPage else { continue }
            let single = PDFDocument()
            single.insert(page, at: 0)
            let out = OutputNaming.next(to: input, ext: "pdf", suffix: "-p\(i + 1)")
            guard single.write(to: out) else { throw ConversionError("Couldn't write page \(i + 1)") }
            outputs.append(out)
        }
        return outputs
    }

    static func convert(_ input: URL, presetID: String) throws -> [URL] {
        switch presetID {
        case "png", "jpg", "jpg70", "jpg100", "tiff", "heic":
            return try renderPages(input, presetID: presetID)
        case "split-pdf":
            return try split(input)
        case "txt", "md":
            let out = OutputNaming.next(to: input, ext: presetID)
            try text(input).write(to: out, atomically: true, encoding: .utf8)
            return [out]
        default: // docx, rtf, html, odt, doc → text first, then textutil
            let tmp = try OutputNaming.tempDir()
            defer { try? FileManager.default.removeItem(at: tmp) }
            let txt = tmp.appendingPathComponent(input.deletingPathExtension().lastPathComponent + ".txt")
            try text(input).write(to: txt, atomically: true, encoding: .utf8)
            return [try DocumentBackend.textutil(txt, to: presetID, nextTo: input)]
        }
    }
}

// MARK: - Text documents (textutil + TextKit)

enum DocumentBackend {
    static let textutilFormats: Set<String> = ["txt", "html", "rtf", "rtfd", "doc", "docx", "wordml", "odt", "webarchive"]
    private static let plainInputs: Set<String> = ["md", "markdown", "text", "txt"]

    /// Converts with textutil; writes the output next to `nextTo`.
    static func textutil(_ input: URL, to format: String, nextTo original: URL) throws -> URL {
        let out = OutputNaming.next(to: original, ext: format)
        var args = ["-convert", format, "-output", out.path]
        if plainInputs.contains(input.pathExtension.lowercased()) { args += ["-format", "txt", "-inputencoding", "UTF-8"] }
        try Tools.run("/usr/bin/textutil", args + [input.path])
        return out
    }

    static func convert(_ input: URL, presetID: String) throws -> URL {
        let src = input.pathExtension.lowercased()
        if src == presetID {
            throw ConversionError("\(input.lastPathComponent) is already \(presetID.uppercased())")
        }
        if plainInputs.contains(src) && presetID == "txt" {
            let out = OutputNaming.next(to: input, ext: "txt")
            try FileManager.default.copyItem(at: input, to: out)
            return out
        }
        switch presetID {
        case "pdf":
            if Tools.soffice != nil { return try OfficeBackend.convert(input, to: "pdf") }
            return try toPDF(input)
        case "md":
            let out = OutputNaming.next(to: input, ext: "md")
            if plainInputs.contains(src) {
                try FileManager.default.copyItem(at: input, to: out)
            } else {
                let tmp = try OutputNaming.tempDir()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let txt = try textutil(input, to: "txt", nextTo: tmp.appendingPathComponent("x.txt"))
                try FileManager.default.moveItem(at: txt, to: out)
            }
            return out
        default:
            guard textutilFormats.contains(presetID) else {
                throw ConversionError("\(presetID.uppercased()) is not supported")
            }
            return try textutil(input, to: presetID, nextTo: input)
        }
    }

    /// Without LibreOffice: textutil → RTF → TextKit laid out on A4 pages → PDF.
    static func toPDF(_ input: URL) throws -> URL {
        let tmp = try OutputNaming.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let rtf: URL
        if input.pathExtension.lowercased() == "rtf" {
            rtf = input
        } else {
            rtf = try textutil(input, to: "rtf", nextTo: tmp.appendingPathComponent("doc.rtf"))
        }
        let attr = try NSAttributedString(url: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                          documentAttributes: nil)
        let out = OutputNaming.next(to: input, ext: "pdf")
        try render(attr, to: out)
        return out
    }

    static func render(_ attr: NSAttributedString, to url: URL) throws {
        let page = CGSize(width: 595, height: 842) // A4
        let margin: CGFloat = 56
        let storage = NSTextStorage(attributedString: attr)
        let lm = NSLayoutManager()
        storage.addLayoutManager(lm)
        var containers: [NSTextContainer] = []
        repeat {
            let tc = NSTextContainer(size: CGSize(width: page.width - 2 * margin, height: page.height - 2 * margin))
            tc.lineFragmentPadding = 0
            lm.addTextContainer(tc)
            containers.append(tc)
        } while NSMaxRange(lm.glyphRange(for: containers.last!)) < lm.numberOfGlyphs && containers.count < 5000

        var box = CGRect(origin: .zero, size: page)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { throw ConversionError("Couldn't create PDF") }
        for tc in containers {
            ctx.beginPDFPage(nil)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: page.height)
            ctx.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            let range = lm.glyphRange(for: tc)
            let origin = CGPoint(x: margin, y: margin)
            lm.drawBackground(forGlyphRange: range, at: origin)
            lm.drawGlyphs(forGlyphRange: range, at: origin)
            NSGraphicsContext.restoreGraphicsState()
            ctx.restoreGState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }
}

// MARK: - LibreOffice (if installed)

enum OfficeBackend {
    static func convert(_ input: URL, to format: String) throws -> URL {
        guard let soffice = Tools.soffice else {
            throw ConversionError("This conversion needs LibreOffice (brew install --cask libreoffice)")
        }
        let tmp = try OutputNaming.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        // Separate profile so it doesn't clash with the user's running LibreOffice.
        let profile = tmp.appendingPathComponent("profile").absoluteString
        try Tools.run(soffice, ["-env:UserInstallation=\(profile)", "--headless", "--convert-to", format,
                                "--outdir", tmp.path, input.path])
        let produced = try FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)
            .first { $0.pathExtension.lowercased() == format }
        guard let produced else { throw ConversionError("LibreOffice produced no output") }
        let out = OutputNaming.next(to: input, ext: format)
        try FileManager.default.moveItem(at: produced, to: out)
        return out
    }
}
