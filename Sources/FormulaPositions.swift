import PDFKit

extension TeX {
    // Formulas can span multiple pages. Keep the original math list untouched
    // and match its printed characters inside the shipped vertical interval.
    func locateFormulaText(_ cells: inout [Cell?], rows: inout [Int: [Cell]], data: Data, sizes: [CGSize]) {
        guard tokens.contains(where: { $0.latex?.edge == .start && Syntax.formulaEnvironments.contains($0.latex!.name) }),
              let doc = PDFDocument(data: data) else { return }
        let ends = tokens.environmentEnds()
        var through = -1
        var cache = [Int:[(String,Cell)]]()
        func glyphs(_ no: Int) -> [(String,Cell)] {
            if let prior = cache[no] { return prior }
            guard let page = doc.page(at:no), let text = page.string else { return [] }
            var offset = 0
            var result = [(String,Cell)]()
            for ch in text {
                defer { offset += ch.utf16.count }
                if ch.isWhitespace || offset >= page.numberOfCharacters { continue }
                let r = page.characterBounds(at:offset)
                if r.isNull || r.height <= 0 || r.width <= 0 { continue }
                let value = String(ch).precomposedStringWithCompatibilityMapping.replacingOccurrences(of:"−",with:"-")
                result.append((value,Cell(page:no,x:r.minX,y:sizes[no].height-r.minY-r.height*0.2,
                                         w:r.width,h:r.height*0.8,d:r.height*0.2)))
            }
            cache[no] = result
            return result
        }
        for first in tokens.indices where first > through {
            guard let end = ends[first], let s = tokens[first].latex, Syntax.formulaEnvironments.contains(s.name),
                let start = cells[first], let last = cells[end], last.page >= start.page else { continue }
            through = end
            let lineMarks = rows.removeValue(forKey:first) ?? []
            var candidates = [(String,Cell)]()
            for page in start.page...last.page {
                let baselines = lineMarks.filter { $0.page == page }.map(\.y)
                let top = page == start.page ? min(start.y, baselines.min() ?? start.y)-4 : 0
                let bottom = page == last.page ? max(last.y, baselines.max() ?? last.y)+4 : sizes[page].height
                candidates += glyphs(page).filter { $0.1.y > top && $0.1.y <= bottom }
            }
            var pos = 0
            var matched = false
            for i in (first+1)..<end {
                let t = tokens[i]
                if t.space || t.newline || t.latex?.environment != nil || ["{","}","&","^","_"].contains(t.text) { continue }
                var value = t.text
                if t.latex != nil {
                    var r = TeXReader(t.text)
                    let cmd = r.command()
                    guard ["text","textrm","textit","textsf","textbf","mathrm","operatorname"].contains(cmd),
                        let body = r.group() else { continue }
                    value = body.filter { !$0.isWhitespace }
                }
                guard !value.isEmpty, pos < candidates.count else { continue }
                let letters = value.map { String($0) }
                for j in pos..<min(pos+48, candidates.count) {
                    guard j+letters.count <= candidates.count, candidates[j].0 == letters[0],
                          letters.indices.allSatisfy({ candidates[j+$0].0 == letters[$0] }) else { continue }
                    var anchor = candidates[j].1
                    let finish = candidates[j+letters.count-1].1
                    anchor.w = max(anchor.w, finish.x+finish.w-anchor.x)
                    cells[i] = anchor
                    pos = j+letters.count
                    matched = true
                    break
                }
            }
            if !matched && !lineMarks.isEmpty { rows[first] = lineMarks }
        }
    }
}
