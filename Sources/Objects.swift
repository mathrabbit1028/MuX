import AppKit
import ImageIO
import UniformTypeIdentifiers

let objectKey = NSAttributedString.Key("MuX.Block")
let marker = "\u{fffc}"
final class BlockBox: NSObject, NSCopying {
    let value: Block
    init(_ block: Block) { value = block }
    func copy(with zone: NSZone? = nil) -> Any { self }
}
struct Span: Codable, Equatable {
    var r: Int, c: Int, bottom: Int, right: Int
    init(_ row: Int, _ col: Int, _ lastRow: Int? = nil, _ lastCol: Int? = nil) {
        r = min(row, lastRow ?? row)
        c = min(col, lastCol ?? col)
        bottom = max(row, lastRow ?? row)
        right = max(col, lastCol ?? col)
    }
    var single: Bool { r == bottom && c == right }
    func overlaps(_ s: Span) -> Bool { r <= s.bottom && bottom >= s.r && c <= s.right && right >= s.c }
    func contains(_ s: Span) -> Bool { r <= s.r && c <= s.c && bottom >= s.bottom && right >= s.right }
}
struct Grid: Codable, Equatable {
    static let rowLimit = 240
    var values: [[String]]
    var widths: [Double]
    var merges = [Span]()
    var decorations: [String: Decoration]?
    var hiddenRules: Set<String>?
    init(rows: Int, cols: Int) {
        values = Array(repeating: Array(repeating: "", count: cols), count: rows)
        widths = Array(repeating: 1 / Double(cols), count: cols)
    }
    var valid: Bool {
        (decorations?.values.allSatisfy { $0.valid } ?? true) && (1...Grid.rowLimit).contains(values.count)
            && (1...10).contains(widths.count)
            && values.allSatisfy { $0.count == widths.count } && widths.allSatisfy { $0 >= 0.039 }
            && abs(widths.reduce(0, +) - 1) < 0.0001
            && merges.enumerated().allSatisfy { i, s in
                s.r >= 0 && s.c >= 0 && s.r <= s.bottom && s.c <= s.right && s.bottom < values.count
                    && s.right < widths.count && !merges.prefix(i).contains(where: { $0.overlaps(s) })
            }
    }
    func region(_ r: Int, _ c: Int) -> Span {
        let s = Span(r, c)
        return merges.first { $0.contains(s) } ?? s
    }
    func expand(_ input: Span) -> Span {
        var s = input
        while let m = merges.first(where: { $0.overlaps(s) && !s.contains($0) }) {
            s = Span(min(m.r, s.r), min(m.c, s.c), max(m.bottom, s.bottom), max(m.right, s.right))
        }
        return s
    }
    func contents(_ s: Span) -> String {
        (s.r...s.bottom).flatMap { row in (s.c...s.right).map { values[row][$0] } }.filter { !$0.isEmpty }.joined(
            separator: " ")
    }
    mutating func set(_ text: String, in s: Span) {
        for r in s.r...s.bottom { for c in s.c...s.right { values[r][c] = "" } }
        values[s.r][s.c] = text
    }
    mutating func merge(_ s: Span, split: Bool) {
        let range = expand(s)
        merges.removeAll { range.overlaps($0) }
        if !split && !range.single { merges.append(range) }
    }
    func edge(_ col: Int) -> Double { widths.prefix(col).reduce(0, +) }
    mutating func move(_ col: Int, to fraction: Double) {
        guard col > 0 && col < widths.count else { return }
        let lo = edge(col - 1)
        let hi = edge(col + 1)
        let x = max(lo + 0.05, min(fraction, hi - 0.05))
        widths[col - 1] = x - lo
        widths[col] = hi - x
    }
}

// The photos field is kept in .mux files for compatibility. A figure
// part can now contain either a raster image or an editable table.
typealias Photo = FigurePart
struct FigurePart: Codable, Equatable {
    var id = UUID()
    var png: Data
    var width: Double = 0.72
    var caption = ""
    var captionRuns: [CellRun]?
    var grid: Grid?
    var label: String?
    var aliases: [String]?
    var originalWidth: Double?
    var originalFloat: String?
    var originalPosition: Placement?
    var originalInline: CGFloat?
    var subfigureAlignment: String?
    // The width within a subfigure is independent of its share of the row.
    var innerImageWidth: Double?
    var imageScale: Double { innerImageWidth ?? 1 }
    // PDF figures are common in LaTeX projects. Keep the editor's existing
    // PNG model, using the first page's crop box and rotation.
    static func pdfFigure(_ url: URL) throws -> Photo {
        guard let document = CGPDFDocument(url as CFURL), let page = document.page(at: 1) else {
            throw Problem("PDF 그림의 첫 페이지를 열지 못했습니다.")
        }
        let crop = page.getBoxRect(.cropBox)
        let size = page.rotationAngle % 180 == 0 ? crop.size : CGSize(width: crop.height, height: crop.width)
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            throw Problem("PDF 그림 크기를 읽지 못했습니다.")
        }
        let scale = min(4, 3600 / max(size.width, size.height))
        let w = max(1, Int(ceil(size.width * scale)))
        let h = max(1, Int(ceil(size.height * scale)))
        guard
            let context = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            throw Problem("PDF를 그림으로 변환하지 못했습니다.")
        }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(rect)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        guard let image = context.makeImage(),
            let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else {
            throw Problem("PDF 그림을 저장하지 못했습니다.")
        }
        return Photo(png: png)
    }
    static func read(_ url: URL) throws -> Photo {
        if url.pathExtension.lowercased() == "pdf" { return try pdfFigure(url) }
        let options =
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 3600,
            ] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
            let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw Problem("이미지를 열지 못했습니다. \(url.lastPathComponent)") }
        return Photo(png: data)
    }
    var aspectHeight: CGFloat {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
            let meta = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let w = meta[kCGImagePropertyPixelWidth] as? NSNumber,
            let h = meta[kCGImagePropertyPixelHeight] as? NSNumber,
            w.doubleValue > 0
        else { return 1 }
        return h.doubleValue / w.doubleValue
    }
    var file: String { "mux-" + id.uuidString + ".png" }
}
func validLabel(_ name: String) -> Bool {
    name.range(of: "^[a-zA-Z0-9][a-zA-Z0-9:._-]{0,79}$", options: .regularExpression) != nil
}
struct Block: Codable, Equatable {
    var grid: Grid?
    var photos: [Photo] = []
    var caption = ""
    var captionRuns: [CellRun]?
    var label = ""
    var position: Placement?
    // Nil keeps the original unbroken layout of older documents.
    var inlineWidth: CGFloat?
    var aliases: [String]?
    var floatSpec: String?
    var floatOptions: String { floatSpec ?? "htbp" }
    var grouped: Bool { photos.count > 1 || photos.first?.subfigureAlignment != nil }
    var isFloat: Bool { position == nil && !inText }
    static func validFloat(_ value: String) -> Bool {
        value.contains(where: { "htbp".contains($0) }) && Set(value).count == value.count
            && value.allSatisfy { "htbp!".contains($0) }
    }
    var grids: [Grid] {
        if let grid { return [grid] }
        return photos.compactMap(\.grid)
    }
    var labels: [String] {
        var result = (label.isEmpty ? [] : [label]) + (aliases ?? [])
        for part in photos {
            if let name = part.label { result.append(name) }
            result += part.aliases ?? []
        }
        return result
    }
    var inText: Bool { inlineWidth != nil && position == nil }
    var valid: Bool {
        (captionRuns?.allSatisfy { $0.style.valid } ?? true)
            && photos.allSatisfy { $0.captionRuns?.allSatisfy { $0.style.valid } ?? true }
            && Self.validFloat(floatOptions) && labels.allSatisfy(validLabel)
            && (inlineWidth.map { (20...10000).contains($0) } ?? true)
            && (position?.valid ?? true) && (label.isEmpty || validLabel(label))
            && (grid.map { $0.valid && photos.isEmpty }
                ?? ((1...6).contains(photos.count)
                    && photos.allSatisfy {
                        (0.08...1).contains($0.width) && ($0.label.map(validLabel) ?? true)
                            && ($0.originalFloat.map(Self.validFloat) ?? true)
                            && ($0.subfigureAlignment.map { ["t","b","c"].contains($0) } ?? true)
                            && (0.08...1).contains($0.imageScale)
                            && ($0.originalWidth.map { (0.08...1).contains($0) } ?? true)
                            && ($0.originalPosition?.valid ?? true)
                            && ($0.originalInline.map { (20...10000).contains($0) } ?? true)
                            && ($0.grid.map { $0.valid && grouped } ?? !$0.png.isEmpty)
                    }
                    && photos.map(\.width).reduce(0, +) <= 1.0001))
    }
    mutating func distribute() {
        guard !photos.isEmpty else { return }
        let width = photos.count == 1 ? 0.72 : 0.92 / Double(photos.count)
        for i in photos.indices { photos[i].width = width }
    }
    mutating func resize(_ i: Int, _ desired: Double) {
        guard photos.indices.contains(i) else { return }
        if photos.count == 1 {
            photos[0].width = min(1, max(0.08, desired))
            return
        }
        let sum = photos.map(\.width).reduce(0, +) - photos[i].width
        let next = min(0.96 - 0.08 * Double(photos.count - 1), max(0.08, desired))
        if next + sum > 0.96 {
            let extra = max(0.00001, sum - 0.08 * Double(photos.count - 1))
            let factor = max(0, 0.96 - next - 0.08 * Double(photos.count - 1)) / extra
            for j in photos.indices where j != i { photos[j].width = 0.08 + (photos[j].width - 0.08) * factor }
        }
        photos[i].width = next
    }
    var string: NSAttributedString {
        var attrs = Style().attrs
        attrs[objectKey] = BlockBox(self)
        return NSAttributedString(string: marker, attributes: attrs)
    }
}
extension Run {
    init(block: Block) {
        self.init(marker)
        self.block = block
    }
}
extension Token {
    var isSource: Bool { math > 0 || latex != nil }
    var display: Bool { math == 2 || block != nil || latex?.display == true }
    var range: NSRange { NSRange(location: start, length: length) }
    var draftText: String {
        if latex?.drawing != nil { return "" }
        if let latex, latex.boxEdge != nil || latex.edge != nil || (latex.name == "item" && latex.listItem) { return "" }
        return block == nil ? text : (block?.grid == nil ? "〔그림〕" : "〔표〕")
    }
}
