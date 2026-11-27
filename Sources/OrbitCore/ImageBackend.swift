import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// JPG presets by quality: jpg (90%), jpg70, jpg100.
enum JPEGPreset {
    static let ids: Set<String> = ["jpg70", "jpg100"]
    static func ext(_ id: String) -> String { ids.contains(id) ? "jpg" : id }
    static func quality(_ id: String) -> Double? {
        switch id { case "jpg70": 0.7; case "jpg100": 1.0; default: nil }
    }
    static func suffix(_ id: String) -> String? {
        switch id { case "jpg70": "-70"; case "jpg100": "-100"; default: nil }
    }
}

enum ImageBackend {
    static let uti: [String: String] = [
        "png": "public.png", "jpg": "public.jpeg", "jpeg": "public.jpeg", "jpe": "public.jpeg",
        "jfif": "public.jpeg", "heic": "public.heic", "heif": "public.heic", "avif": "public.avif",
        "tif": "public.tiff", "tiff": "public.tiff", "bmp": "com.microsoft.bmp",
        "gif": "com.compuserve.gif", "ico": "com.microsoft.ico", "icns": "com.apple.icns",
        "psd": "com.adobe.photoshop-image", "tga": "com.truevision.tga-image", "jp2": "public.jpeg-2000",
    ]

    private static let writable: Set<String> = {
        let ids = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        return Set(ids)
    }()

    static func canWrite(_ ext: String) -> Bool {
        let ext = ext.lowercased()
        if ext == "webp" { return Tools.cwebp != nil || Tools.ffmpeg != nil }
        guard let id = uti[ext] else { return false }
        return writable.contains(id)
    }

    // MARK: Reading

    static func load(_ url: URL, scale: Double = 1, maxPixel: Int? = nil) throws -> (CGImage, dpi: Double) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0 else {
            throw ConversionError("Couldn't read image: \(url.lastPathComponent)")
        }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        let dpi = props[kCGImagePropertyDPIWidth] as? Double ?? 72

        var opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, // apply EXIF orientation
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if max(w, h) > 0 {
            var px = Int((Double(max(w, h)) * scale).rounded())
            if let m = maxPixel { px = min(px, m) }
            opts[kCGImageSourceThumbnailMaxPixelSize] = max(px, 1)
        }
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw ConversionError("Couldn't decode image: \(url.lastPathComponent)")
        }
        return (img, dpi > 0 ? dpi : 72)
    }

    /// Photo metadata worth keeping (date taken, camera, GPS, copyright…), minus anything that
    /// would be wrong after conversion: orientation is already applied, and pixel sizes may change.
    static func metadata(_ url: URL) -> [CFString: Any] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return [:] }
        var keep: [CFString: Any] = [:]
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyExifAuxDictionary, kCGImagePropertyGPSDictionary,
                    kCGImagePropertyTIFFDictionary, kCGImagePropertyIPTCDictionary] {
            guard var dict = props[key] as? [CFString: Any] else { continue }
            dict[kCGImagePropertyTIFFOrientation] = nil
            dict[kCGImagePropertyExifPixelXDimension] = nil
            dict[kCGImagePropertyExifPixelYDimension] = nil
            keep[key] = dict
        }
        return keep
    }

    // MARK: Transforms

    static func flatten(_ img: CGImage, background: CGColor = CGColor(gray: 1, alpha: 1)) -> CGImage {
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return img }
        let r = CGRect(x: 0, y: 0, width: img.width, height: img.height)
        ctx.setFillColor(background)
        ctx.fill(r)
        ctx.draw(img, in: r)
        return ctx.makeImage() ?? img
    }

    static func padToSquare(_ img: CGImage, side: Int) -> CGImage {
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        let s = min(Double(side) / Double(img.width), Double(side) / Double(img.height))
        let w = Double(img.width) * s, h = Double(img.height) * s
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: (Double(side) - w) / 2, y: (Double(side) - h) / 2, width: w, height: h))
        return ctx.makeImage() ?? img
    }

    static func grayscale(_ img: CGImage) -> CGImage {
        let ci = CIImage(cgImage: img).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        return CIContext().createCGImage(ci, from: ci.extent) ?? img
    }

    // MARK: Writing

    static func write(_ img: CGImage, to url: URL, ext: String, quality: Double? = nil, dpi: Double = 72,
                      metadata: [CFString: Any] = [:]) throws {
        let ext = ext.lowercased()
        if ext == "webp" { return try writeWebP(img, to: url, quality: quality ?? 0.85) }
        guard let type = uti[ext] else { throw ConversionError("Can't write \(ext.uppercased())") }

        var image = img
        switch ext {
        case "jpg", "jpeg", "jpe", "jfif", "bmp":
            image = flatten(img)
        case "ico":
            if max(img.width, img.height) > 256 || img.width != img.height { image = padToSquare(img, side: 256) }
        case "icns":
            let m = max(img.width, img.height)
            image = padToSquare(img, side: m >= 1024 ? 1024 : m >= 512 ? 512 : 256)
        default: break
        }

        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil) else {
            throw ConversionError("Couldn't create \(ext.uppercased())")
        }
        var props: [CFString: Any] = metadata
        props[kCGImagePropertyDPIWidth] = dpi
        props[kCGImagePropertyDPIHeight] = dpi
        props[kCGImagePropertyOrientation] = 1
        if let q = quality { props[kCGImageDestinationLossyCompressionQuality] = q }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw ConversionError("Couldn't write \(ext.uppercased())")
        }
    }

    private static func writeWebP(_ img: CGImage, to url: URL, quality: Double) throws {
        let tmp = try OutputNaming.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let png = tmp.appendingPathComponent("in.png")
        try write(img, to: png, ext: "png")
        let q = String(Int(quality * 100))
        if let cwebp = Tools.cwebp {
            try Tools.run(cwebp, ["-quiet", "-q", q, "-alpha_q", "100", png.path, "-o", url.path])
        } else if let ffmpeg = Tools.ffmpeg {
            try Tools.run(ffmpeg, ["-hide_banner", "-nostdin", "-y", "-i", png.path, "-quality", q, url.path])
        } else {
            throw ConversionError("WEBP needs cwebp or ffmpeg (brew install webp)")
        }
    }

    static func pdf(from images: [(CGImage, Double)], to url: URL) throws {
        guard let ctx = CGContext(url as CFURL, mediaBox: nil, nil) else {
            throw ConversionError("Couldn't create PDF")
        }
        for (img, dpi) in images {
            let s = 72.0 / dpi
            var box = CGRect(x: 0, y: 0, width: Double(img.width) * s, height: Double(img.height) * s)
            ctx.beginPage(mediaBox: &box)
            ctx.draw(img, in: box)
            ctx.endPage()
        }
        ctx.closePDF()
    }

    // MARK: Entry point

    static func convert(_ input: URL, presetID: String) throws -> URL {
        let srcExt = input.pathExtension.lowercased()
        switch presetID {
        case "pdf":
            let out = OutputNaming.next(to: input, ext: "pdf")
            let (img, dpi) = try load(input)
            try pdf(from: [(img, dpi)], to: out)
            return out
        case "half", "gray":
            let ext = canWrite(srcExt) ? srcExt : "png"
            let out = OutputNaming.next(to: input, ext: ext, suffix: presetID == "half" ? "-half" : "-gray")
            var (img, dpi) = try load(input, scale: presetID == "half" ? 0.5 : 1)
            if presetID == "gray" { img = grayscale(img) }
            try write(img, to: out, ext: ext, quality: 0.9, dpi: dpi, metadata: metadata(input))
            return out
        default:
            let ext = JPEGPreset.ext(presetID)
            let quality: Double? = JPEGPreset.quality(presetID) ?? (["jpg", "heic", "avif", "webp", "jp2"].contains(ext) ? 0.9 : nil)
            let sameExt = srcExt == ext || (ext == "jpg" && ["jpeg", "jpe", "jfif"].contains(srcExt))
            let out = OutputNaming.next(to: input, ext: ext, suffix: sameExt ? (JPEGPreset.suffix(presetID) ?? (ext == "jpg" ? "-90" : "-copy")) : "")
            let (img, dpi) = try load(input, maxPixel: ext == "ico" ? 256 : nil)
            try write(img, to: out, ext: ext, quality: quality, dpi: dpi, metadata: metadata(input))
            return out
        }
    }

    static func singlePDF(_ inputs: [URL]) throws -> URL {
        guard let first = inputs.first else { throw ConversionError("No files") }
        let out = inputs.count == 1
            ? OutputNaming.next(to: first, ext: "pdf")
            : OutputNaming.unique(dir: first.deletingLastPathComponent(), base: "Images", ext: "pdf")
        try pdf(from: inputs.map { try load($0) }.map { ($0.0, $0.dpi) }, to: out)
        return out
    }
}
