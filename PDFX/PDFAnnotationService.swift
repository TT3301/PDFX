import Foundation
import PDFKit
import UIKit

enum AnnotationTool: String, CaseIterable, Identifiable {
    case select
    case highlight
    case underline
    case strikeOut
    case note
    case freeText
    case ink
    case rectangle
    case ellipse
    case line
    case signature
    case eraser

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "选择"
        case .highlight: return "高亮"
        case .underline: return "下划线"
        case .strikeOut: return "删除线"
        case .note: return "便签"
        case .freeText: return "文本框"
        case .ink: return "手写"
        case .rectangle: return "矩形"
        case .ellipse: return "椭圆"
        case .line: return "直线"
        case .signature: return "签名"
        case .eraser: return "删除注释"
        }
    }

    var systemImage: String {
        switch self {
        case .select: return "hand.point.up.left"
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .strikeOut: return "strikethrough"
        case .note: return "note.text"
        case .freeText: return "textbox"
        case .ink: return "pencil.tip"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .signature: return "signature"
        case .eraser: return "eraser"
        }
    }

    var isMarkup: Bool {
        self == .highlight || self == .underline || self == .strikeOut
    }

    var isPageTool: Bool {
        !isMarkup && self != .select
    }

    /// Line width applies to freehand strokes and vector shapes only.
    var supportsLineWidth: Bool {
        switch self {
        case .ink, .rectangle, .ellipse, .line:
            return true
        default:
            return false
        }
    }

    /// Highlighters stay yellow; text, ink and shapes default to a high-contrast red.
    @MainActor
    var defaultColor: UIColor {
        switch self {
        case .highlight, .underline, .strikeOut, .note:
            return .systemYellow
        case .signature:
            return .black
        case .eraser, .select:
            return .systemRed
        default:
            return .systemRed
        }
    }

    var defaultLineWidth: CGFloat {
        supportsLineWidth ? 2.5 : 1.5
    }
}

/// Presets exposed by the floating annotation status bar.
@MainActor
enum AnnotationPalette {
    struct ColorPreset: Identifiable {
        let name: String
        let color: UIColor
        var id: String { name }
    }

    static let colors: [ColorPreset] = [
        ColorPreset(name: "黄", color: .systemYellow),
        ColorPreset(name: "红", color: .systemRed),
        ColorPreset(name: "蓝", color: .systemBlue),
        ColorPreset(name: "绿", color: .systemGreen),
        ColorPreset(name: "黑", color: .black)
    ]

    static let lineWidths: [CGFloat] = [1.5, 2.5, 4.0]
}

enum PDFSaveError: LocalizedError {
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .writeFailed:
            return "写入 PDF 失败。"
        }
    }
}

@MainActor
enum PDFDocumentStore {
    static func save(_ document: PDFDocument, to url: URL, password: String?) throws {
        let temp = url.deletingLastPathComponent()
            .appendingPathComponent(".pdfx-\(UUID().uuidString).pdf")
        let options: [PDFDocumentWriteOption: Any]? = {
            guard let password, !password.isEmpty else { return nil }
            return [.userPasswordOption: password, .ownerPasswordOption: password]
        }()
        let written: Bool
        if let options {
            written = document.write(to: temp, withOptions: options)
        } else {
            written = document.write(to: temp)
        }
        guard written else {
            try? FileManager.default.removeItem(at: temp)
            throw PDFSaveError.writeFailed
        }
        do {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }
}

@MainActor
enum PDFAnnotationService {
    static func addMarkup(type: PDFAnnotationSubtype, selection: PDFSelection, color: UIColor) -> Int {
        var count = 0
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let bounds = line.bounds(for: page)
                guard !bounds.isNull, bounds.width > 0, bounds.height > 0 else { continue }
                let annotation = PDFAnnotation(bounds: bounds, forType: type, withProperties: nil)
                annotation.color = color
                annotation.quadrilateralPoints = [
                    NSValue(cgPoint: CGPoint(x: 0, y: bounds.height)),
                    NSValue(cgPoint: CGPoint(x: bounds.width, y: bounds.height)),
                    NSValue(cgPoint: CGPoint(x: 0, y: 0)),
                    NSValue(cgPoint: CGPoint(x: bounds.width, y: 0))
                ]
                page.addAnnotation(annotation)
                count += 1
            }
        }
        return count
    }

    @discardableResult
    static func addNote(at point: CGPoint, page: PDFPage, text: String) -> PDFAnnotation {
        let bounds = CGRect(x: point.x, y: point.y, width: 32, height: 32)
        let annotation = PDFAnnotation(bounds: bounds, forType: .text, withProperties: nil)
        annotation.contents = text
        annotation.color = .systemYellow
        annotation.iconType = .comment
        page.addAnnotation(annotation)
        return annotation
    }

    @discardableResult
    static func addFreeText(at point: CGPoint, page: PDFPage, text: String, color: UIColor) -> PDFAnnotation {
        let width = min(max(240, CGFloat(text.count) * 8), 420)
        let bounds = CGRect(x: point.x, y: point.y, width: width, height: 60)
        let annotation = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
        annotation.contents = text
        annotation.font = UIFont.systemFont(ofSize: 14)
        annotation.fontColor = color
        annotation.color = UIColor.systemYellow.withAlphaComponent(0.15)
        page.addAnnotation(annotation)
        return annotation
    }

    @discardableResult
    static func addInk(strokes: [[CGPoint]], page: PDFPage, color: UIColor, lineWidth: CGFloat) -> PDFAnnotation? {
        let allPoints = strokes.flatMap { $0 }
        guard let first = allPoints.first else { return nil }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for point in allPoints {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        let bounds = CGRect(x: minX, y: minY, width: max(maxX - minX, 1), height: max(maxY - minY, 1))
            .insetBy(dx: -lineWidth, dy: -lineWidth)

        let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        annotation.color = color
        let border = PDFBorder()
        border.lineWidth = lineWidth
        annotation.border = border

        for stroke in strokes where stroke.count >= 2 {
            let path = UIBezierPath()
            let start = stroke[0]
            path.move(to: CGPoint(x: start.x - bounds.minX, y: start.y - bounds.minY))
            for point in stroke.dropFirst() {
                path.addLine(to: CGPoint(x: point.x - bounds.minX, y: point.y - bounds.minY))
            }
            annotation.add(path)
        }
        page.addAnnotation(annotation)
        return annotation
    }

    @discardableResult
    static func addShape(type: PDFAnnotationSubtype, rect: CGRect, page: PDFPage, color: UIColor, lineWidth: CGFloat) -> PDFAnnotation? {
        let normalized = rect.standardized
        guard normalized.width > 1, normalized.height > 1 else { return nil }
        let annotation = PDFAnnotation(bounds: normalized, forType: type, withProperties: nil)
        annotation.color = color
        let border = PDFBorder()
        border.lineWidth = lineWidth
        annotation.border = border
        page.addAnnotation(annotation)
        return annotation
    }

    @discardableResult
    static func addLine(from start: CGPoint, to end: CGPoint, page: PDFPage, color: UIColor, lineWidth: CGFloat) -> PDFAnnotation? {
        let rect = CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: max(abs(end.x - start.x), 1),
            height: max(abs(end.y - start.y), 1)
        ).insetBy(dx: -lineWidth, dy: -lineWidth)
        let annotation = PDFAnnotation(bounds: rect, forType: .line, withProperties: nil)
        annotation.color = color
        let border = PDFBorder()
        border.lineWidth = lineWidth
        annotation.border = border
        // startPoint/endPoint are in annotation space (relative to bounds.origin);
        // page coordinates would push the line outside the clipped bounds.
        annotation.startPoint = CGPoint(x: start.x - rect.minX, y: start.y - rect.minY)
        annotation.endPoint = CGPoint(x: end.x - rect.minX, y: end.y - rect.minY)
        page.addAnnotation(annotation)
        return annotation
    }
}
