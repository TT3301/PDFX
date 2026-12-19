import Foundation

enum OOXML {
    static func escape(_ text: String) -> String {
        sanitize(text)
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    /// Drops characters XML 1.0 forbids (C0 controls except tab/LF/CR, plus
    /// U+FFFE/U+FFFF). Word/Excel/WPS reject the whole part otherwise.
    static func sanitize(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars where isXMLValid(scalar) {
            result.unicodeScalars.append(scalar)
        }
        return result
    }

    private static func isXMLValid(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09, 0x0A, 0x0D:
            return true
        case 0x20...0xD7FF:
            return true
        case 0xE000...0xFFFD:
            return true
        case 0x10000...0x10FFFF:
            return true
        default:
            return false
        }
    }
}

enum DocxWriter {
    static func makeDocument(from text: String) -> Data {
        var body = ""
        let paragraphs = text.components(separatedBy: .newlines)
        for paragraph in paragraphs {
            if paragraph.isEmpty {
                body += "<w:p/>"
            } else {
                body += "<w:p><w:r><w:t xml:space=\"preserve\">\(OOXML.escape(paragraph))</w:t></w:r></w:p>"
            }
        }

        let documentXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>\(body)<w:sectPr><w:pgSz w:w="11906" w:h="16838"/></w:sectPr></w:body></w:document>
        """

        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>
        """

        let rels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
        """

        var zip = ZipWriter()
        zip.add(name: "[Content_Types].xml", string: contentTypes)
        zip.add(name: "_rels/.rels", string: rels)
        zip.add(name: "word/document.xml", string: documentXML)
        return zip.finalize()
    }
}

enum XlsxWriter {
    static func makeWorkbook(from text: String) -> Data {
        let lines = text.components(separatedBy: .newlines)
        var rows = ""
        for (rowIndex, line) in lines.enumerated() {
            let columns = splitColumns(line)
            var cells = ""
            for (columnIndex, value) in columns.enumerated() {
                let reference = "\(columnName(columnIndex))\(rowIndex + 1)"
                cells += "<c r=\"\(reference)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(OOXML.escape(value))</t></is></c>"
            }
            rows += "<row r=\"\(rowIndex + 1)\">\(cells)</row>"
        }

        let sheetXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>\(rows)</sheetData></worksheet>
        """

        let workbookXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>
        """

        let workbookRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>
        """

        let styles = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts><fills count="1"><fill><patternFill patternType="none"/></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/></cellXfs></styleSheet>
        """

        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>
        """

        let rels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>
        """

        var zip = ZipWriter()
        zip.add(name: "[Content_Types].xml", string: contentTypes)
        zip.add(name: "_rels/.rels", string: rels)
        zip.add(name: "xl/workbook.xml", string: workbookXML)
        zip.add(name: "xl/_rels/workbook.xml.rels", string: workbookRels)
        zip.add(name: "xl/styles.xml", string: styles)
        zip.add(name: "xl/worksheets/sheet1.xml", string: sheetXML)
        return zip.finalize()
    }

    /// Excel's hard column limit (XFD).
    private static let maxColumns = 16_384

    /// Tabs win; otherwise split on runs of two or more ASCII spaces or on
    /// full-width spaces, so ordinary sentences stay in a single cell.
    private static func splitColumns(_ line: String) -> [String] {
        if line.contains("\t") {
            return Array(line.components(separatedBy: "\t").prefix(maxColumns))
        }
        let scalars = Array(line.unicodeScalars)
        var columns: [String] = []
        var current = ""
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "\u{3000}" {
                columns.append(current)
                current = ""
                while index < scalars.count, scalars[index] == "\u{3000}" {
                    index += 1
                }
                continue
            }
            if scalar == " " {
                var end = index
                while end < scalars.count, scalars[end] == " " {
                    end += 1
                }
                if end - index >= 2 {
                    columns.append(current)
                    current = ""
                    index = end
                    continue
                }
            }
            current.unicodeScalars.append(scalar)
            index += 1
        }
        columns.append(current)
        return Array(columns.prefix(maxColumns))
    }

    private static func columnName(_ index: Int) -> String {
        var value = index + 1
        var result = ""
        while value > 0 {
            let remainder = (value - 1) % 26
            result = String(UnicodeScalar(65 + remainder)!) + result
            value = (value - 1) / 26
        }
        return result
    }
}
