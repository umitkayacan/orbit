import Foundation

/// CSV ↔ XLSX is done without external tools; everything else goes to LibreOffice.
enum SpreadsheetBackend {
    static func convert(_ input: URL, presetID: String) throws -> URL {
        let src = input.pathExtension.lowercased()
        if src == presetID { throw ConversionError("\(input.lastPathComponent) is already \(presetID.uppercased())") }
        switch (src, presetID) {
        case ("csv", "xlsx"), ("tsv", "xlsx"):
            let text = try String(contentsOf: input, encoding: .utf8)
            let out = OutputNaming.next(to: input, ext: "xlsx")
            try XLSX.write(rows: CSV.parse(text, separator: src == "tsv" ? "\t" : CSV.sniff(text)), to: out)
            return out
        case ("xlsx", "csv"):
            let out = OutputNaming.next(to: input, ext: "csv")
            try CSV.format(XLSX.readFirstSheet(input)).write(to: out, atomically: true, encoding: .utf8)
            return out
        case ("tsv", "csv"):
            let out = OutputNaming.next(to: input, ext: "csv")
            let rows = CSV.parse(try String(contentsOf: input, encoding: .utf8), separator: "\t")
            try CSV.format(rows).write(to: out, atomically: true, encoding: .utf8)
            return out
        default:
            return try OfficeBackend.convert(input, to: presetID)
        }
    }

    static func needsOffice(_ presetID: String) -> Bool { !["csv", "xlsx"].contains(presetID) }
}

enum CSV {
    static func sniff(_ text: String) -> Character {
        let firstLine = text.prefix { $0 != "\n" }
        let semis = firstLine.filter { $0 == ";" }.count, commas = firstLine.filter { $0 == "," }.count
        return semis > commas ? ";" : ","
    }

    static func parse(_ text: String, separator: Character = ",") -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var inQuotes = false
        var it = text.makeIterator()
        var pending: Character? = nil
        while let c = pending ?? it.next() {
            pending = nil
            if inQuotes {
                if c == "\"" {
                    if let n = it.next() {
                        if n == "\"" { field.append("\"") } else { inQuotes = false; pending = n }
                    } else { inQuotes = false }
                } else { field.append(c) }
            } else if c == "\"" {
                inQuotes = true
            } else if c == separator {
                row.append(field); field = ""
            } else if c == "\n" || c == "\r\n" || c == "\r" {
                row.append(field); rows.append(row); row = []; field = ""
            } else {
                field.append(c)
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    static func format(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { f in
                f.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" })
                    ? "\"" + f.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : f
            }.joined(separator: ",")
        }.joined(separator: "\n") + "\n"
    }
}

/// Minimal Office Open XML workbook reader/writer.
public enum XLSX {
    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func column(_ i: Int) -> String {
        var n = i + 1, s = ""
        while n > 0 { let r = (n - 1) % 26; s = String(UnicodeScalar(65 + r)!) + s; n = (n - 1) / 26 }
        return s
    }

    public static func write(rows: [[String]], to url: URL) throws {
        let tmp = try OutputNaming.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        var sheet = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"# +
            #"<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>"#
        for (r, row) in rows.enumerated() {
            sheet += #"<row r="\#(r + 1)">"#
            for (c, value) in row.enumerated() where !value.isEmpty {
                let ref = column(c) + String(r + 1)
                if Double(value) != nil, value.first.map({ $0.isNumber || $0 == "-" }) == true,
                   !value.hasPrefix("0") || value == "0" || value.hasPrefix("0.") {
                    sheet += #"<c r="\#(ref)"><v>\#(value)</v></c>"#
                } else {
                    sheet += #"<c r="\#(ref)" t="inlineStr"><is><t xml:space="preserve">\#(esc(value))</t></is></c>"#
                }
            }
            sheet += "</row>"
        }
        sheet += "</sheetData></worksheet>"

        let files: [String: String] = [
            "[Content_Types].xml": #"""
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>
            """#,
            "_rels/.rels": #"""
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>
            """#,
            "xl/workbook.xml": #"""
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>
            """#,
            "xl/_rels/workbook.xml.rels": #"""
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>
            """#,
            "xl/styles.xml": #"""
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/></cellXfs></styleSheet>
            """#,
            "xl/worksheets/sheet1.xml": sheet,
        ]
        for (path, content) in files {
            let f = tmp.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: f, atomically: true, encoding: .utf8)
        }
        let zipOut = tmp.appendingPathComponent("out.xlsx")
        try Tools.run("/usr/bin/zip", ["-X", "-r", "-q", zipOut.path, "[Content_Types].xml", "_rels", "xl"], cwd: tmp)
        try FileManager.default.moveItem(at: zipOut, to: url)
    }

    static func readFirstSheet(_ url: URL) throws -> [[String]] {
        let entries = try Tools.run("/usr/bin/unzip", ["-Z1", url.path]).split(separator: "\n").map(String.init)
        guard let sheetPath = entries.filter({ $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") })
            .sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }).first else {
            throw ConversionError("No worksheet found")
        }
        var shared: [String] = []
        if entries.contains("xl/sharedStrings.xml") {
            let data = Data(try Tools.run("/usr/bin/unzip", ["-p", url.path, "xl/sharedStrings.xml"]).utf8)
            let p = SharedStringsParser()
            let xp = XMLParser(data: data); xp.delegate = p; xp.parse()
            shared = p.strings
        }
        let data = Data(try Tools.run("/usr/bin/unzip", ["-p", url.path, sheetPath]).utf8)
        let p = SheetParser(shared: shared)
        let xp = XMLParser(data: data); xp.delegate = p; xp.parse()
        return p.rows
    }

    private final class SharedStringsParser: NSObject, XMLParserDelegate {
        var strings: [String] = []
        private var current = "", inT = false
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            if e == "si" { current = "" } else if e == "t" { inT = true }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { if inT { current += s } }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            if e == "t" { inT = false } else if e == "si" { strings.append(current) }
        }
    }

    private final class SheetParser: NSObject, XMLParserDelegate {
        let shared: [String]
        var rows: [[String]] = []
        private var row: [Int: String] = [:]
        private var col = 0, type = "", value = "", capture = false
        init(shared: [String]) { self.shared = shared }

        static func colIndex(_ ref: String) -> Int {
            var n = 0
            for ch in ref.unicodeScalars where ch.properties.isAlphabetic { n = n * 26 + Int(ch.value) - 64 }
            return max(n - 1, 0)
        }

        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            switch e {
            case "row":
                row = [:]; col = 0
                if let r = a["r"], let n = Int(r) { while rows.count < n - 1 { rows.append([]) } }
            case "c":
                col = a["r"].map(Self.colIndex) ?? (row.keys.max().map { $0 + 1 } ?? 0)
                type = a["t"] ?? ""; value = ""
            case "v", "t": capture = true
            default: break
            }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { if capture { value += s } }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            switch e {
            case "v", "t": capture = false
            case "c":
                if type == "s", let i = Int(value), i < shared.count { row[col] = shared[i] }
                else if type == "b" { row[col] = value == "1" ? "TRUE" : "FALSE" }
                else { row[col] = value }
            case "row":
                let width = (row.keys.max() ?? -1) + 1
                rows.append((0..<width).map { row[$0] ?? "" })
            default: break
            }
        }
    }
}
