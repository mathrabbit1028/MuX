import PDFKit

extension TeX {
    // In PGF and graphicx containers XeTeX records positions before the PDF
    // transform. Use a printed word on each line as a reference for the
    // translation/scale. Ordinary paragraphs and native boxes never pay this cost.
    func locateTransformedText(_ cells: inout [Cell?], data: Data, sizes: [CGSize]) {
        let transformed = settings.classProfile.declarations().transformedEnvironments
            .union(["tcolorbox", "tcbox", "resizebox", "scalebox", "adjustbox"])
        guard tokens.contains(where: { ($0.latex?.boxEdge ?? $0.latex?.edge) == .start && transformed.contains($0.latex!.name) }),
            let pdf = PDFDocument(data: data)
        else { return }
        var depth = 0
        var line = [Int]()
        var source = [Int: NSString]()
        var offset = [Int: Int]()
        func finish() {
            defer { line = [] }
            guard let first = line.first, let origin = cells[first], let page = pdf.page(at: origin.page) else {
                return
            }
            let no = origin.page
            if source[no] == nil { source[no] = (page.string ?? "") as NSString }
            guard let printed = source[no] else { return }
            var groups = [[Int]]()
            var word = [Int]()
            for i in line {
                if tokens[i].space || tokens[i].isSource || tokens[i].block != nil {
                    if !word.isEmpty {
                        groups.append(word)
                        word = []
                    }
                } else {
                    word.append(i)
                }
            }
            if !word.isEmpty { groups.append(word) }
            if groups.isEmpty {
                for i in line where tokens[i].latex.map({ EditableText.inlineCommands.contains($0.name) }) == true {
                    groups.append([i])
                }
            }
            for indices in groups.sorted(by: { $0.count > $1.count }) {
                guard let a = cells[indices.first!], let b = cells[indices.last!], b.x + b.w > a.x else { continue }
                var key = indices.map { tokens[$0].text }.joined()
                if tokens[indices[0]].isSource {
                    var reader = TeXReader(key)
                    _ = reader.command()
                    key = reader.group() ?? ""
                }
                if key.isEmpty { continue }
                var cursor = min(printed.length, offset[no] ?? 0)
                var best: (rect: CGRect, end: Int, distance: CGFloat)?
                for _ in 0..<128 {
                    let range = printed.range(
                        of: key, options: .literal,
                        range: NSRange(location: cursor, length: printed.length - cursor))
                    guard range.location != NSNotFound else { break }
                    cursor = NSMaxRange(range)
                    guard let selection = page.selection(for: range) else { continue }
                    let rect = selection.bounds(for: page)
                    guard rect.height > 0, rect.width > 0 else { continue }
                    let distance = abs(rect.minX - a.x) + abs(sizes[no].height - rect.midY - a.y)
                    if best == nil || best!.distance > distance { best = (rect, cursor, distance) }
                }
                guard let result = best else { continue }
                offset[no] = result.end
                let dx = result.rect.width / (b.x + b.w - a.x)
                let scale = abs(dx - 1) < 0.03 ? 1 : dx
                let h = result.rect.height
                let y = sizes[no].height - result.rect.maxY + h * 0.8
                for index in line {
                    guard var c = cells[index] else { continue }
                    c.x = result.rect.minX + (c.x - a.x) * scale
                    c.w *= scale
                    c.y = y
                    if !tokens[index].isSource {
                        c.h = h * 0.96
                        c.d = h * 0.28
                    }
                    cells[index] = c
                }
                return
            }
        }
        for (i, t) in tokens.enumerated() {
            if let box = t.latex, let edge = box.boxEdge ?? box.edge, transformed.contains(box.name) {
                finish()
                depth += edge == .start ? 1 : -1
                continue
            }
            guard depth > 0 else { continue }
            guard let current = cells[i], !t.newline else {
                finish()
                continue
            }
            if let k = line.last, let before = cells[k],
                before.page != current.page || abs(current.y - before.y) > 0.5
            {
                finish()
            }
            line.append(i)
        }
        finish()
    }
}
