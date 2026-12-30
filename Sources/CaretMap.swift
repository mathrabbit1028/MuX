import AppKit

// Positions are in PDF points. A stop joins the two glyph edges at a text
// boundary, except at a soft wrap where one UTF-16 offset belongs to two rows.
struct CaretMap {
    struct Stop {
        var offset: Int
        var cell: Cell
        var left: Int?
        var right: Int?
        var line = 0
        var upstream: Bool { right == nil && left != nil }
    }
    struct Line {
        let page, column: Int
        let baseline: CGFloat
        var indices = [Int]()
        var height: CGFloat = 0
        var depth: CGFloat = 0
        var center: CGFloat { baseline + (depth - height) / 2 }
    }
    private(set) var stops = [Stop]()
    private(set) var lines = [Line]()
    private let split: CGFloat?
    private let stride: CGFloat
    private let margin: CGFloat

    init(tokens: [Token], cells: [Cell], layout: Layout?, twoColumns: Bool) {
        let metrics = layout?.metrics
        let width = layout?.sizes.first?.width ?? 595
        margin = (metrics?.left ?? 26) * 72 / 25.4
        let right = (metrics?.right ?? 26) * 72 / 25.4
        let gap = (metrics?.gap ?? 4) * 72 / 25.4
        split = twoColumns ? (width + margin - right) / 2 : nil
        stride = twoColumns ? (width - margin - right + gap) / 2 : 0
        guard !tokens.isEmpty, tokens.count == cells.count else { return }

        let skipped = TeX.separators(in: tokens)
        var native = 0
        var listing = false
        var lastDirective: Syntax?
        var separate = false
        for (i, t) in tokens.enumerated() {
            let c = cells[i]
            if let tag = t.latex {
                if let edge = tag.edge, Syntax.native.contains(tag.name) {
                    native += edge == .start ? 1 : -1
                    if tag.literalListing { listing = edge == .start }
                }
                if tag.flow { lastDirective = tag }
                if tag.edge != nil || tag.boxEdge != nil || tag.listItem { separate = true }
                if tag.listItem || tag.edge == .start || tag.boxEdge == .start {
                    // An empty item's strut is measured on the item itself. Its
                    // following separator may instead be mapped to the next row.
                    var j = i + 1
                    while j < tokens.count && tokens[j].space { j += 1 }
                    let offset = j < tokens.count ? tokens[j].start : t.end
                    if j < tokens.count && tokens[j].newline { j += 1 }
                    while j < tokens.count && tokens[j].space { j += 1 }
                    if j < tokens.count, let next = tokens[j].latex,
                        (tag.listItem && (next.listItem || next.edge == .end))
                        || (!tag.listItem && (next.edge == .end || next.boxEdge == .end) && next.name == tag.name)
                    {
                        var blank = tag.boxEdge != nil ? cells[j] : c
                        if tag.listItem && c.w > 0 { blank.x += c.w + 5 }
                        add(offset, blank, right: i)
                    }
                    continue
                }
                if tag.name == "label" {
                    if i+1 == tokens.count || tokens[i+1].newline {
                        add(t.end, c, right: i, bridge: !separate)
                    }
                    continue
                }
                if tag.edge != nil || tag.boxEdge != nil || tag.drawing != nil || c.w == 0
                    || tag.horizontalFlow && t.printedArgument == nil {
                    continue
                }
            }
            if t.length == 0 {
                var empty = c
                // TeX deliberately emits no extra line after a final environment.
                // Give the outer paragraph its own editor-only insertion point.
                if let tag = lastDirective, tag.edge == .end || tag.boxEdge == .end,
                    let prev = stops.last?.cell {
                    empty = prev
                    if tag.edge != nil || tag.environment != nil {
                        empty.x = margin + columnOrigin(prev.x)
                        empty.y = prev.y + max(18, prev.d + 15)
                        empty.h = 10
                        empty.d = 3
                    } else {
                        empty.x += 4
                    }
                }
                add(t.start, empty, right: i, bridge: !separate)
                continue
            }
            if native > 0 {
                if listing {
                    if t.newline && i > 0 && tokens[i-1].latex?.literalListing == true { continue }
                } else if c.w == 0 || t.newline { continue }
            } else if skipped.contains(i) { continue }
            lastDirective = nil
            if t.newline {
                if stops.last?.offset != t.start { add(t.start, c, right: i, bridge: !separate) }
            } else {
                var start = c
                var end = c
                if let rows = layout?.displayRows[i], layout?.tokens[i] == t {
                    start = rows.first ?? c
                    end = rows.last ?? c
                }
                if t.block != nil {
                    start.y -= start.h - 13
                    start.h = 13
                    start.d = 5
                    end = start
                }
                end.x += end.w
                // Labels and other invisible commands can separate two edges
                // of the same printed boundary. Prefer the following text.
                add(t.start, start, right: i, bridge: !separate)
                add(t.end, end, left: i)
            }
            separate = t.newline
        }
        if stops.isEmpty { add(tokens.last!.end, cells.last!, right: tokens.count-1) }
        groupLines()
    }

    private mutating func add(_ offset: Int, _ position: Cell, left: Int? = nil, right: Int? = nil, bridge: Bool = false) {
        var cell = position
        cell.w = 0
        if right != nil, let last = stops.last, last.cell.page == cell.page,
            abs(last.cell.y - cell.y) < 1.5,
            last.offset == offset || bridge && abs(last.cell.x - cell.x) < 0.5 {
            stops[stops.count-1] = Stop(offset: offset, cell: cell, left: last.left, right: right)
        } else {
            stops.append(Stop(offset: offset, cell: cell, left: left, right: right))
        }
    }

    private func column(_ x: CGFloat) -> Int { x > (split ?? .greatestFiniteMagnitude) ? 1 : 0 }
    private func columnOrigin(_ x: CGFloat) -> CGFloat { column(x) == 0 ? 0 : stride }

    private mutating func groupLines() {
        // Keep source order for left/right. Floats, boxes and columns can
        // reorder baselines, so up/down use a separate visual index.
        let order = stops.indices.sorted {
            let a = stops[$0].cell, b = stops[$1].cell
            if a.page != b.page { return a.page < b.page }
            if column(a.x) != column(b.x) { return a.x < b.x }
            return a.y < b.y
        }
        for i in order {
            let cell = stops[i].cell
            let col = column(cell.x)
            if lines.last.map({ $0.page != cell.page || $0.column != col || abs($0.baseline-cell.y) >= 1.5 }) ?? true {
                lines.append(Line(page: cell.page, column: col, baseline: cell.y))
            }
            let j = lines.count - 1
            stops[i].line = j
            lines[j].indices.append(i)
            lines[j].height = max(lines[j].height, cell.h)
            lines[j].depth = max(lines[j].depth, cell.d)
        }
    }

    func index(_ offset: Int, upstream: Bool = false) -> Int? {
        guard !stops.isEmpty else { return nil }
        var lo = 0, hi = stops.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if stops[mid].offset < offset { lo = mid + 1 } else { hi = mid }
        }
        if lo == stops.count { return lo - 1 }
        if stops[lo].offset != offset {
            return upstream && lo > 0 ? lo - 1 : lo
        }
        if !upstream && lo + 1 < stops.count && stops[lo+1].offset == offset { return lo + 1 }
        return lo
    }

    func horizontal(_ offset: Int, forward: Bool) -> Stop? {
        guard let i = index(offset, upstream: !forward) else { return nil }
        let j = forward ? (stops[i].offset > offset ? i : i + 1) : (stops[i].offset < offset ? i : i - 1)
        guard stops.indices.contains(j) else { return nil }
        return stops[j]
    }

    func vertical(from i: Int, down: Bool, preferredX: inout CGFloat?) -> Stop? {
        let current = stops[i]
        let x = preferredX ?? current.cell.x - columnOrigin(current.cell.x)
        preferredX = x
        let j = current.line + (down ? 1 : -1)
        guard lines.indices.contains(j) else { return nil }
        return nearest(on: lines[j], x: x + CGFloat(lines[j].column) * stride)
    }

    private func nearest(on line: Line, x: CGFloat, within range: NSRange? = nil) -> Stop? {
        var best: Stop?
        var distance = CGFloat.greatestFiniteMagnitude
        for i in line.indices {
            let stop = stops[i]
            if let range, stop.offset < range.location || stop.offset > NSMaxRange(range) { continue }
            let dx = abs(stop.cell.x - x)
            if dx < distance { best = stop; distance = dx }
        }
        return best
    }

    func hit(page: Int, point: CGPoint, within range: NSRange?) -> Stop? {
        var best: Stop?
        var score = CGFloat.greatestFiniteMagnitude
        let col = column(point.x)
        for line in lines where line.page == page {
            let dy = abs(line.center - point.y)
            let cost = dy + (line.column == col ? 0 : 10000)
            if cost < score, let stop = nearest(on: line, x: point.x, within: range) {
                score = cost
                best = stop
            }
        }
        return best
    }
}

extension Paper {
    var carets: CaretMap {
        if let cachedCarets { return cachedCarets }
        let result = CaretMap(tokens: tokens, cells: cells, layout: layoutPDF, twoColumns: twoColumns)
        cachedCarets = result
        return result
    }

    func caret(_ index: Int) -> CGRect {
        let map = carets
        guard let i = map.index(index, upstream: upstreamOffset == index) else { return .zero }
        let stop = map.stops[i]
        var r = convertCell(stop.cell)
        r.size.width = 1.6
        if r.height > 34 * zoom, let k = stop.right ?? stop.left, tokens[k].math > 0 {
            r.origin.y += (r.height - 18 * zoom) / 2
            r.size.height = 18 * zoom
        }
        return r
    }

    func insertion(at point: CGPoint) -> (offset: Int, token: Int, upstream: Bool) {
        guard let page = pages.indices.min(by: {
            abs(pages[$0].midY - point.y) < abs(pages[$1].midY - point.y)
        }) else { return (0,0,false) }
        let local = CGPoint(x: (point.x - pages[page].minX)/zoom, y: (point.y - pages[page].minY)/zoom)
        let map = carets
        let box = measuredBoxes().first { $0.1.contains(point) }?.0
        // Preserve the source editor for printed arguments, wrapped commands
        // and shapes even when their target differs from the text insertion.
        if let layoutPDF {
            for (i, rows) in layoutPDF.displayRows
            where tokens.indices.contains(i) && tokens[i] == layoutPDF.tokens[i] {
                for c in rows where c.page == page && c.rect.contains(local) {
                    let trailing = local.x >= c.rect.midX
                    return (trailing ? tokens[i].end : tokens[i].start, i, trailing)
                }
            }
        }
        guard let stop = map.hit(page: page, point: local, within: box?.body)
            ?? map.hit(page: page, point: local, within: nil)
            ?? map.stops.min(by: { abs($0.cell.page-page) < abs($1.cell.page-page) })
        else { return (0,0,false) }
        let owner = (local.x < stop.cell.x ? stop.left : stop.right) ?? stop.right ?? stop.left ?? 0
        if !tokens[owner].isSource && cells[owner].w > 0 && cells[owner].rect.contains(local) {
            return (stop.offset, owner, stop.upstream)
        }
        for k in commandIndices where cells[k].page == page && cells[k].w > 0 && cells[k].rect.contains(local) {
            if let box, tokens[k].start < box.start.end || tokens[k].start >= box.end.start { continue }
            if tokens[k].latex?.listItem == true, let i = map.index(tokens[k].end) {
                return (map.stops[i].offset, k, false)
            }
            return (stop.offset, k, stop.upstream)
        }
        return (stop.offset, owner, stop.upstream)
    }

    func hit(_ point: NSPoint) -> (Int, Int) {
        let target = insertion(at: point)
        return (target.offset, target.token)
    }

    func moveCaret(to point: NSPoint, extend: Bool) {
        let target = insertion(at: point)
        moveTo(target.offset, extend: extend, upstream: target.upstream)
    }

    func arrow(_ code: UInt16, extend: Bool, command: Bool = false) {
        let r = selectedRange()
        if r.length == 0 { anchor = r.location }
        let cursor = r.location == anchor ? NSMaxRange(r) : r.location
        let map = carets
        guard let current = map.index(cursor, upstream: upstreamOffset == cursor) else { return }
        var target: CaretMap.Stop?
        var x: CGFloat?
        if command {
            let row = map.lines[map.stops[current].line]
            switch code {
            case 123: target = row.indices.map { map.stops[$0] }.min { $0.cell.x < $1.cell.x }
            case 124: target = row.indices.map { map.stops[$0] }.max { $0.cell.x < $1.cell.x }
            case 125: target = map.stops.last
            default: target = map.stops.first
            }
        } else if code == 123 || code == 124 {
            if r.length > 0 && !extend {
                let edge = code == 123 ? r.location : NSMaxRange(r)
                if let i = map.index(edge, upstream: code == 123) { target = map.stops[i] }
            } else {
                target = map.horizontal(cursor, forward: code == 124)
            }
        } else {
            x = preferredX
            target = map.vertical(from: current, down: code == 125, preferredX: &x)
        }
        guard let target else { return }
        moveTo(target.offset, extend: extend, upstream: target.upstream)
        preferredX = x
        finishMathIfOutside()
        showCaret()
    }
}
