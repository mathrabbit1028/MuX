import AppKit

// Recognize only expressions that can be represented without dropping text.
// More elaborate TeX keeps its original source and native layout.
struct ColumnSpec {
    var alignment = [Int]()
    var widths = [Double?]()
    var rules = Set<Int>()
    init?(_ text: String) {
        var r = TeXReader(text)
        while !r.done {
            r.spaces()
            if r.done { break }
            if r.take("|") {
                rules.insert(alignment.count)
                continue
            }
            var prefix: Int?
            if r.take(">") {
                guard let directive = r.group()?.filter({ !$0.isWhitespace }),
                    let align = ["\\centering": 1, "\\raggedleft": 2, "\\raggedright": 0][
                        directive.replacingOccurrences(of: "\\arraybackslash", with: "")]
                else { return nil }
                prefix = align
                r.spaces()
            }
            guard let ch = r.here, "lcrXpmb".contains(ch), alignment.count < 10 else { return nil }
            r.i += 1
            alignment.append(prefix ?? (ch == "c" ? 1 : ch == "r" ? 2 : 0))
            if "pmb".contains(ch) {
                guard let dim = r.group(), let w = Self.dimension(dim) else { return nil }
                widths.append(w)
            } else {
                widths.append(nil)
            }
        }
        guard !alignment.isEmpty else { return nil }
    }

    static func dimension(_ value: String) -> Double? {
        let text = value.filter { !$0.isWhitespace }
        for (unit, scale) in [
            ("\\linewidth", 1.0), ("\\columnwidth", 1.0), ("\\textwidth", 1.0),
            ("cm", 1 / 16.0), ("mm", 1 / 160.0), ("pt", 1 / 455.0), ("in", 2.54 / 16.0),
        ] where text.hasSuffix(unit) {
            let raw = text.dropLast(unit.count)
            guard let n = Double(raw.isEmpty ? "1" : String(raw)), n.isFinite, n > 0, n < 10000 else { return nil }
            return n * scale
        }
        return nil
    }

    func apply(to grid: inout Grid, preservingCells: Bool = false) -> Bool {
        guard grid.widths.count == alignment.count else { return false }
        if widths.contains(where: { $0 != nil }) {
            let specified = widths.compactMap { $0 }
            let rest = max(0.04, 1 - specified.reduce(0, +)) / Double(max(1, widths.count - specified.count))
            let lengths = widths.map { $0 ?? rest }
            let sum = lengths.reduce(0, +)
            grid.widths = lengths.map { $0 / sum }
        }
        var hidden = grid.hiddenRules ?? []
        for c in alignment.indices {
            if preservingCells && grid.decoration(0, c).style.align == alignment[c] { continue }
            grid.changeStyle(in: Span(0, c, grid.values.count - 1, c)) { $0.align = alignment[c] }
        }
        for c in 0...alignment.count {
            if preservingCells && rules.contains(c) == grid.vertical(0, c) { continue }
            for r in grid.values.indices {
                let key = "v\(r).\(c)"
                if rules.contains(c) { hidden.remove(key) } else { hidden.insert(key) }
            }
        }
        grid.hiddenRules = hidden.isEmpty ? nil : hidden
        return grid.valid
    }
}

extension TeXImport {
    static let objectEnvironments: Set<String> = [
        "figure", "table", "tabular", "tabular*", "tabularx", "subfigure", "subtable",
    ]

    func editableGrid(_ name: String, _ body: String) -> Grid? {
        guard !body.contains("\\begin") else { return nil }
        var r = TeXReader(body)
        if name == "tabularx" || name == "tabular*" { guard r.group() != nil else { return nil } }
        _ = r.group(true)
        guard let columns = r.group(), let spec = ColumnSpec(columns) else { return nil }
        var grid: Grid
        if r.rest.trimmedTeX.isEmpty {
            grid = Grid(rows: 1, cols: spec.alignment.count)
        } else {
            guard let parsed = table(name, body), warnings.isEmpty else { return nil }
            grid = parsed
        }
        guard spec.apply(to: &grid) else { return nil }
        // A border belongs to the boundary before the next row, including
        // the trailing boundary after the final row.
        var hidden = grid.hiddenRules ?? []
        let rows = TeXReader(r.rest).split("\\\\")
        for row in 0...grid.values.count {
            let line = rows.indices.contains(row) ? rows[row] : ""
            let ruled = ["\\hline", "\\toprule", "\\midrule", "\\bottomrule"].contains(where: line.hasPrefix)
            if !ruled {
                for c in grid.widths.indices { hidden.insert("h\(row).\(c)") }
            }
        }
        grid.hiddenRules = hidden.isEmpty ? nil : hidden
        return grid
    }

    func editableObject(_ raw: String, images: [String: Photo] = [:]) -> Block? {
        var outer = TeXReader(raw.trimmedTeX)
        let cmd = outer.command()
        var result: Block
        if cmd == "includegraphics" {
            outer = TeXReader(raw.trimmedTeX)
            guard let b = readContents(&outer, images: images, group: false) else { return nil }
            result = b
        } else {
            guard cmd == "begin", let name = outer.group(), Self.objectEnvironments.contains(name),
                let body = outer.environment(name), outer.done
            else { return nil }
            if name.hasPrefix("tabular") {
                guard let grid = editableGrid(name, body) else { return nil }
                result = Block(grid: grid)
            } else if name == "subfigure" || name == "subtable" {
                guard let part = readPart(body, images: images) else { return nil }
                result = Block(photos: [part])
            } else {
                var r = TeXReader(body)
                let spec = r.group(true)?.filter { !$0.isWhitespace }
                guard spec.map(Block.validFloat) ?? true, let block = readContents(&r, images: images, group: true)
                else { return nil }
                result = block
                if let spec { result.floatSpec = spec }
            }
        }
        if let grid = result.grid, grid.values.count > 24 { result.inlineWidth = 10000 }
        return result.valid && warnings.isEmpty && embeddedObjects.isEmpty ? result : nil
    }

    private func readPart(_ body: String, images: [String: Photo]) -> Photo? {
        var r = TeXReader(body)
        let align = r.group(true)?.trimmedTeX ?? "t"
        guard ["t", "b", "c"].contains(align), let raw = r.group(), let width = ColumnSpec.dimension(raw),
            (0.08...1).contains(width), let b = readContents(&r, images: images, group: false)
        else { return nil }
        var part = FigurePart(b)
        if b.grid == nil, part.width != 1 { part.innerImageWidth = part.width }
        part.width = width
        part.subfigureAlignment = align
        return part
    }

    func readGraphic(_ r: inout TeXReader, images: [String: Photo], defaultWidth: Double = 0.72) -> Photo? {
        var check = r
        let options = check.group(true)
        guard let path = check.group()?.trimmedTeX else { return nil }
        var width: Double?
        if let options {
            for setting in LayoutCode.options(options) {
                let pair = setting.split(separator: "=", maxSplits: 1)
                guard pair.count == 2, pair[0].trimmingCharacters(in: .whitespaces) == "width",
                    let length = ColumnSpec.dimension(String(pair[1])), (0.08...1).contains(length)
                else { return nil }
                width = length
            }
        }
        var photo: Photo
        if let stored = images[path] {
            photo = Photo(id: stored.id, png: stored.png)
            r = check
        } else {
            guard let loaded = image(&r) else { return nil }
            photo = loaded
            // PDF rasterization is the same operation as regular image import.
            warnings = warnings.filter { !$0.hasPrefix("PDF 그림은 첫 페이지") }
        }
        photo.width = width ?? defaultWidth
        return photo
    }

    private func readContents(_ r: inout TeXReader, images: [String: Photo], group: Bool) -> Block? {
        var b = Block()
        var sub = false
        while !r.done {
            r.spaces()
            if r.done { break }
            if r.take(Character(marker)) {
                guard b.grid == nil, b.photos.isEmpty, b.caption.isEmpty, b.labels.isEmpty,
                    let existing = embeddedObjects.popFirst(), group || !existing.grouped
                else { return nil }
                b = existing
                sub = b.grouped
                continue
            }
            guard r.here == "\\" else { return nil }
            let command = r.command()
            switch command {
            case "centering", "hfill", "quad", "qquad": continue
            case "begin":
                guard let name = r.group(), let inner = r.environment(name) else { return nil }
                if name == "subfigure" || name == "subtable" {
                    guard group, b.grid == nil, sub || b.photos.isEmpty,
                        let part = readPart(inner, images: images)
                    else { return nil }
                    sub = true
                    b.photos.append(part)
                } else if name == "tabular" || name == "tabularx" || name == "tabular*" {
                    guard b.grid == nil, b.photos.isEmpty, let grid = editableGrid(name, inner) else { return nil }
                    b.grid = grid
                } else {
                    return nil
                }
            case "includegraphics":
                guard !sub, b.grid == nil, group || b.photos.isEmpty,
                    let photo = readGraphic(&r, images: images, defaultWidth: group ? 0.72 : 1)
                else { return nil }
                b.photos.append(photo)
            case "caption", "captionof":
                guard b.captionRuns == nil && b.caption.isEmpty else { return nil }
                if command == "captionof" {
                    guard let type = r.group(), ["table", "figure"].contains(type) else { return nil }
                }
                guard (r.group(true) ?? "").isEmpty, let source = r.group() else { return nil }
                let pieces = inline(source, .caption(!group))
                b.setCaption(pieces, -1)
            case "label":
                guard let label = r.group(), validLabel(label) else { return nil }
                if b.label.isEmpty { b.label = label } else { b.aliases = (b.aliases ?? []) + [label] }
            default: return nil
            }
        }
        guard b.grid != nil || !b.photos.isEmpty else { return nil }
        if !sub && b.photos.count > 1 && b.photos.map(\.width).reduce(0, +) > 1 { b.distribute() }
        return b.valid ? b : nil
    }
}

extension MuXDocument {
    // Wait for the outermost closing delimiter. A tabular or graphic inside
    // a partially typed figure must not turn into an attachment prematurely.
    func objectReplacements(
        custom: Declarations, intersecting inserted: NSRange, project: URL?,
        images: [String: Photo], attachments: [Int: Block] = [:]
    ) -> [(NSRange, NSAttributedString)] {
        let source = string
        guard source.contains("\\end") || source.contains("\\includegraphics") else { return [] }
        let ns = source as NSString
        let end = NSMaxRange(inserted)
        let matches = Syntax.env.matches(in: source, range: NSRange(location: 0, length: ns.length))
        var pending = [(String, Int)]()
        var candidates = [NSRange]()
        var excluded = IndexSet()
        for match in matches {
            let name = ns.substring(with: match.range(at: 2))
            guard TeXImport.objectEnvironments.contains(name) || Syntax.structured.contains(name) else { continue }
            let start = match.range.location
            if start >= end && pending.isEmpty { break }
            var slash = start
            while slash > 0 && ns.character(at: slash - 1) == 92 { slash -= 1 }
            if (start - slash) % 2 != 0 { continue }
            if ns.substring(with: match.range(at: 1)) == "begin" {
                pending.append((name, start))
            } else if let last = pending.last, last.0 == name {
                pending.removeLast()
                guard pending.isEmpty else { continue }
                let stop = NSMaxRange(match.range)
                excluded.insert(integersIn: last.1..<stop)
                if TeXImport.objectEnvironments.contains(name) && stop > inserted.location {
                    candidates.append(NSRange(location: last.1, length: stop - last.1))
                }
            }
        }
        if let first = pending.first { excluded.insert(integersIn: first.1..<ns.length) }
        guard !candidates.isEmpty || source.contains("\\includegraphics") else { return [] }
        let parts = tokens(custom: custom, splitBoxes: false)
        var starts = Set<Int>()
        var depth = 0
        for t in parts where t.start < end {
            if t.text == "{" {
                depth += 1
                continue
            }
            if t.text == "}" {
                depth = max(0, depth - 1)
                continue
            }
            guard depth == 0, let s = t.latex else { continue }
            if s.edge == .start { starts.insert(t.start) }
            if s.name == "includegraphics", !excluded.contains(t.start), t.end > inserted.location,
                t.text.hasSuffix("}")
            {
                starts.insert(t.start)
                candidates.append(t.range)
            }
        }
        var result = [(NSRange, NSAttributedString)]()
        for range in candidates.sorted(by: { $0.location < $1.location }) where starts.contains(range.location) {
            let raw = ns.substring(with: range)
            guard raw.utf8.count <= 1_000_000 else { continue }
            let reader = TeXImport(fragmentWith: custom, project: project)
            if raw.contains(marker) {
                let blocks = attachments.keys.filter { NSLocationInRange($0, range) }.sorted().compactMap {
                    attachments[$0]
                }
                guard blocks.count == raw.filter({ String($0) == marker }).count else { continue }
                reader.embeddedObjects = blocks[...]
            }
            guard let block = reader.editableObject(TeXReader.clean(raw), images: images) else { continue }
            result.append((range, block.string))
        }
        return result
    }

    // Earlier versions could save plain, complete tabular code in .mux.
    // Do not flatten rich text or reinterpret specialized imported layouts.
    func upgradeRawObjects() -> MuXDocument {
        guard settings.imported == nil, string.contains("\\end{") else { return self }
        let value = NSMutableAttributedString(attributedString: attributed)
        let full = NSRange(location: 0, length: value.length)
        let changes = objectReplacements(
            custom: settings.classProfile.declarations(), intersecting: full,
            project: nil, images: [:])
        for (range, object) in changes.reversed() {
            var span = NSRange()
            _ = value.attribute(styleKey, at: range.location, longestEffectiveRange: &span, in: range)
            if span == range { value.replaceCharacters(in: range, with: object) }
        }
        return changes.isEmpty ? self : MuXDocument.capture(value, settings)
    }
}
