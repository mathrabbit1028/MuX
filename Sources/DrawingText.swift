import Foundation

extension Syntax {
    // TikZ parses coordinates, options and path operators itself. Only a node's
    // final group is actual text. Never put glyph measurement macros in a path.
    static func splitDrawing(_ source: NSString, _ range: Range<Int>,
                             _ tokens: inout [Int: (Int, Syntax)]) {
        let limit = range.upperBound
        func char(_ p: Int) -> unichar { p < limit ? source.character(at: p) : 0 }
        func letter(_ c: unichar) -> Bool { (65...90).contains(c) || (97...122).contains(c) || c == 64 }
        func skipComment(_ p: Int) -> Int {
            var q = p
            while q < limit && char(q) != 10 && char(q) != 13 { q += 1 }
            return q
        }
        func endGroup(_ p: Int) -> Int? {
            let left = char(p)
            let right: unichar = left == 91 ? 93 : left == 40 ? 41 : 125
            var levels = 1, braces = 0, q = p + 1
            while q < limit {
                let c = char(q)
                if c == 92 { q += 2; continue }
                if c == 37 { q = skipComment(q); continue }
                if left != 123 && c == 123 { braces += 1 }
                if braces == 0 {
                    if c == left { levels += 1 }
                    if c == right { levels -= 1 }
                    if levels == 0 { return q }
                }
                if left != 123 && c == 125 { braces = max(0, braces-1) }
                q += 1
            }
            return nil
        }
        var start = range.lowerBound
        var spans = [Range<Int>]()
        var node = false
        func flush(_ end: Int) {
            defer { spans = []; start = end; node = false }
            guard start < end else { return }
            let statement = NSRange(location: start, length: end-start)
            var name = ""
            if char(start) == 92 {
                var q = start + 1
                while q < end && letter(char(q)) { q += 1 }
                name = source.substring(with: NSRange(location: start+1, length: q-start-1))
            }
            var from = start
            func emit(_ to: Int) {
                guard to > from else { return }
                tokens[from] = (to-from, Syntax(name: name, display: false, drawing: statement))
            }
            for label in spans {
                emit(label.lowerBound)
                from = label.upperBound
            }
            emit(end)
        }
        var i = start
        while i < limit {
            let c = char(i)
            if i == start && (c == 32 || c == 9 || c == 10 || c == 13) {
                i += 1
                start = i
            } else if let (length, tag) = tokens[i], tag.environment != nil, tag.edge != nil || tag.boxEdge != nil {
                flush(i)
                i += length
                start = i
            } else if i == start, let (length, tag) = tokens[i],
                      ["tikzset", "pgfplotsset", "color", "definecolor", "colorlet"].contains(tag.name) {
                i += length
                flush(i)
            } else if c == 37 {
                i = skipComment(i)
                if source.character(at: start) == 37 { flush(i) }
            } else if c == 59 {
                i += 1
                flush(i)
            } else if c == 91 || c == 40 || c == 123 {
                guard let last = endGroup(i) else { break }
                if c == 123 && node {
                    spans.append((i+1)..<last)
                    node = false
                }
                i = last + 1
            } else if c == 92 || letter(c) {
                if c == 92 { i += 1 }
                let word = i
                while i < limit && letter(char(i)) { i += 1 }
                if i == word { i = min(limit, i+1) }
                else if i-word == 4 && source.substring(with: NSRange(location: word,length: 4)) == "node" {
                    node = true
                }
            } else { i += 1 }
        }
        flush(limit)
    }
}

extension TeX {
    // XeTeX's savepos is upstream of the PDF transformation used by the
    // xdvipdfmx PGF driver. Record its affine map around each shipped box.
    // This also works for repeated labels, formula-only nodes and rotated text.
    var drawingHelpers: String {
        guard mapping, tokens.contains(where: { $0.latex?.name == "tikzpicture" }) else { return "" }
        return #"""
        \makeatletter
        \let\MuXPGFBox\pgfsys@hboxsynced
        \def\MuXDiagram{%
          \let\pgfsys@hboxsynced\MuXNodeBox}
        \def\MuXNodeBox#1{%
          \pdfsavepos
          \edef\MuXNodePos{\noexpand\write\MuXStream{G \noexpand\number\noexpand\pdflastxpos\space\noexpand\number\noexpand\pdflastypos\space\number\pgf@pt@x\space\number\pgf@pt@y\space\pgf@pt@aa\space\pgf@pt@ab\space\pgf@pt@ba\space\pgf@pt@bb}}%
          \MuXNodePos\MuXPGFBox#1\write\MuXStream{g}}
        \def\MuXPathMark#1{%
          \ifdim\pgf@pathminx>\pgf@pathmaxx\else
          \pdfsavepos
          \edef\MuXPathPos{\noexpand\write\MuXStream{K #1 \noexpand\number\noexpand\MuXPage\space\noexpand\number\noexpand\pdflastxpos\space\noexpand\number\noexpand\pdflastypos\space\number\pgf@pathminx\space\number\pgf@pathminy\space\number\pgf@pathmaxx\space\number\pgf@pathmaxy}}%
          \MuXPathPos\fi}
        \makeatother
        """# + "\n"
    }
}

struct DiagramPositions {
    private var transforms = [CGAffineTransform]()
    mutating func consume(_ line: Substring, _ n: [Int], sizes: [CGSize], cells: inout [Cell?]) -> Bool {
        let scale = 65536.0 * 1.00375
        switch line.first {
        case "G":
            let v = line.split(separator: " ").compactMap { Double($0) }
            guard v.count == 8, v.allSatisfy(\.isFinite) else { return true }
            let x = v[0]/scale, y = v[1]/scale
            transforms.append(CGAffineTransform(a: v[4], b: v[5], c: v[6], d: v[7],
                tx: x + v[2]/scale - v[4]*x - v[6]*y, ty: y + v[3]/scale - v[5]*x - v[7]*y))
        case "g": _ = transforms.popLast()
        case "K":
            guard n.count == 8, cells.indices.contains(n[0]), sizes.indices.contains(n[1]-1) else { return true }
            let page = n[1]-1
            func pt(_ k: Int) -> CGFloat { CGFloat(n[k])/scale }
            let w = max(3,pt(6)-pt(4)), h = max(3,pt(7)-pt(5))
            cells[n[0]] = convert(Cell(page: page, x: pt(2)+(pt(4)+pt(6)-w)/2,
                y: sizes[page].height-pt(3)-(pt(5)+pt(7))/2, w:w, h:h/2, d:h/2), sizes[page].height)
        default: return false
        }
        return true
    }
    func convert(_ cell: Cell, _ height: CGFloat) -> Cell {
        if transforms.isEmpty { return cell }
        var rect = CGRect(x: cell.x, y: height - cell.y - cell.d, width: cell.w, height: cell.h+cell.d)
        for m in transforms.reversed() { rect = rect.applying(m) }
        let above = rect.height * cell.h / max(0.01, cell.h+cell.d)
        return Cell(page: cell.page, x: rect.minX, y: height-rect.maxY+above,
                    w: rect.width, h: above, d: rect.height-above)
    }
}
