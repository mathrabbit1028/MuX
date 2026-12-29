import AppKit

struct GutterMark {
    let index: Int
    let text: String
    var object: ObjectCommand?
    var format: InlineCommand?
    var embedded: EnvironmentPair?
    var boundary: Token?
    var offset: CGFloat = 0
    var overflow = [GutterMark]()

    static func collect(_ tokens: [Token], custom: Declarations = Declarations()) -> [GutterMark] {
        var marks = [GutterMark]()
        var nativeDepth = 0
        for (i, t) in tokens.enumerated() {
            if let tag = t.latex, let edge = tag.edge, Syntax.native.contains(tag.name) {
                nativeDepth += edge == .start ? 1 : -1
            }
            if t.isSource {
                let pairs = EnvironmentPair.embedded(in: t, custom: custom)
                if !pairs.isEmpty {
                    let edges = pairs.flatMap { pair in
                        [pair.start, pair.end].map { Self(index: i, text: $0.markerText, embedded: pair, boundary: $0) }
                    }
                    marks += edges.sorted { $0.boundary!.start < $1.boundary!.start }
                    continue
                }
            }
            if let block = t.block {
                let commands = ObjectCommand.all(block).filter { nativeDepth == 0 || $0.kind != .figure }
                for (k, action) in commands.enumerated() {
                    let offset = CGFloat(k) / CGFloat(max(1, commands.count - 1))
                    marks.append(Self(index: i, text: action.title, object: action, offset: offset))
                }
            } else if let syntax = t.latex {
                if let path = syntax.drawing, path.location != t.start || syntax.name.isEmpty { continue }
                if syntax.boxEdge == .end && syntax.environment == nil { continue }
                let text = syntax.drawing == nil ? t.markerText : "\\" + syntax.name
                marks.append(Self(index: i, text: text))
            } else if !t.isSource && !t.newline && t.length > 0,
                i == 0 || t.style != tokens[i - 1].style || tokens[i - 1].isSource || tokens[i - 1].newline
                    || tokens[i - 1].block != nil
            {
                for cmd in InlineCommand.commands(for: t.style) {
                    marks.append(Self(index: i, text: "\\" + cmd.name, format: cmd))
                }
            }
        }
        return marks
    }
}

extension Paper {
    typealias Badge = (Int, CGRect, GutterMark)
    func commandBadges() -> [Badge] {
        guard showCommands, !gutterMarks.isEmpty else { return [] }
        var columns = [Int: [Badge]]()
        var result = [Badge]()
        let font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)
        for mark in gutterMarks where cells.indices.contains(mark.index) {
            let i = mark.index
            var c = cells[i]
            if mark.boundary?.latex?.edge == .end, let last = matchingLayout(i)?.displayRows[i]?.last { c = last }
            if mark.object != nil, let fragments = matchingLayout(i)?.fragments[i], !fragments.isEmpty {
                c = fragments[Int((CGFloat(fragments.count - 1) * mark.offset).rounded())]
            }
            guard pages.indices.contains(c.page) else { continue }
            let page = pages[c.page]
            let right = twoColumns && c.x * zoom > page.width / 2
            let margin = ((right ? layoutPDF?.metrics?.right : layoutPDF?.metrics?.left) ?? 24) * 72 / 25.4 * zoom
            // Leave room for the drag grip of the selected block.
            let safe = max(0, margin - 28)
            let width = (mark.text as NSString).size(withAttributes: [.font: font]).width
            let w = min(164, max(54, ceil(width) + 12), safe + page.minX - 3)
            // Anchor each marker against the same text margin. Long names
            // extend out into the workspace without covering the paragraph.
            let left = max(3, page.minX + safe - w)
            let x = right ? bounds.width - left - w : left
            let rect = convertCell(c)
            // An empty item's strut and its zero-width delimiters share a
            // baseline but have different heights. Keep ties in source order.
            let y = mark.object == nil ? page.minY + (c.y - 4) * zoom : rect.minY + mark.offset * rect.height
            columns[2 * c.page + (right ? 1 : 0), default: []].append(
                (i, CGRect(x: x, y: floor(y - 9), width: w, height: 18), mark))
        }
        for key in columns.keys.sorted() {
            let page = pages[key / 2]
            let capacity = max(1, Int((page.height - 8) / 19))
            var entries = columns[key]!
            if entries.count > capacity {
                func priority(_ entry: Badge) -> Int {
                    let t = tokens[entry.0]
                    if entry.2.boundary != nil || entry.2.object?.environment != nil || t.latex?.edge != nil ||
                       t.latex?.environment != nil { return 0 }
                    if entry.2.format != nil { return 4 }
                    if cells[entry.0].w > 0 { return 3 }
                    return t.text.contains("[") || t.text.contains("{") ? 1 : 2
                }
                let ordered = entries.indices.sorted { priority(entries[$0]) < priority(entries[$1]) }
                let kept = Set(ordered.prefix(capacity - 1))
                let more = entries.indices.filter { !kept.contains($0) }.map { entries[$0].2 }
                entries = entries.indices.filter { kept.contains($0) }.map { entries[$0] }
                let x = key % 2 == 0 ? page.minX - 40 : page.maxX - 62
                let rect = CGRect(x: max(3, min(bounds.width - 105, x)), y: page.maxY - 22, width: 102, height: 18)
                let mark = GutterMark(index: more[0].index, text: "추가 명령  +\(more.count)", overflow: more)
                entries.append((mark.index, rect, mark))
            }
            // A float's last node can be drawn above its first one. Preserve
            // the nesting order of markers even if their baselines disagree.
            entries.sort { $0.0 < $1.0 }
            let step = min(21, floor((page.height - 8) / CGFloat(max(1, entries.count))))
            // Pack a collision cluster around its average baseline. Greedily
            // pushing only down makes the last of many nested tags drift offscreen.
            var groups = [(count:Int, origin:CGFloat)]()
            for (offset,entry) in entries.enumerated() {
                var origin = entry.1.minY - CGFloat(offset)*step
                var count = 1
                while let prior = groups.last, prior.origin > origin {
                    groups.removeLast()
                    origin = (origin*CGFloat(count) + prior.origin*CGFloat(prior.count)) / CGFloat(count+prior.count)
                    count += prior.count
                }
                groups.append((count,origin))
            }
            var i = 0
            for group in groups {
                let origin = min(page.maxY-4-step*CGFloat(entries.count),max(page.minY+4,group.origin))
                for _ in 0..<group.count {
                    var entry = entries[i]
                    entry.1.origin.y = floor(origin) + CGFloat(i)*step
                    result.append(entry)
                    i += 1
                }
            }
        }
        return result
    }

    func selectMark(_ mark: GutterMark, edit: Bool) {
        guard tokens.indices.contains(mark.index) else { return }
        if !mark.overflow.isEmpty, let window {
            let menu = NSMenu()
            for item in mark.overflow {
                let hint = tokens[item.index].text.prefix(24).replacingOccurrences(of: "\n", with: " ")
                let label = item.text + (item.format != nil ? "   " + hint : "")
                menu.option(label) { [weak self] in self?.selectMark(item, edit: true) }
            }
            menu.popUp(positioning: nil, at: convert(window.mouseLocationOutsideOfEventStream, from: nil), in: self)
            return
        }
        let token = tokens[mark.index]
        if let boundary = mark.boundary {
            selectCommand(boundary.range)
            if edit { openCommand?(boundary.range) }
        } else if let action = mark.object, let b = token.block {
            photoIndex = max(0, action.part)
            selectedSpan = Span(0, 0)
            selectCommand(token.range)
            if edit {
                if action.kind == .graphic, let rect = pictureRect(mark.index, action.part) {
                    editObjectSource(action, at: mark.index, rect: rect)
                } else if action.kind == .caption, let rect = captionTargets(mark.index).first(where: { $0.0 == action.part })?.1 {
                    editObjectSource(action, at: mark.index, rect: rect)
                } else { openObjectCommand?(action, token.range) }
            }
            if !b.photos.indices.contains(photoIndex) { photoIndex = 0 }
        } else if let format = mark.format {
            if edit && format.hasText { editFormattedText(format, index: mark.index); return }
            var last = mark.index
            while tokens.indices.contains(last + 1) {
                let next = tokens[last + 1]
                if next.style != token.style || next.isSource || next.block != nil || next.newline { break }
                last += 1
            }
            let range = NSUnionRange(token.range, tokens[last].range)
            selectCommand(range)
            if edit { openInlineCommand?(format, range) }
        } else if token.latex?.boxEdge == .start, token.latex?.environment == nil, let pair = framePair(token.range) {
            moveTo(pair.start.end)
            if edit { openBoxCommand?(pair) }
        } else {
            if edit { editPrintedCommand(mark.index) }
            else { selectCommand(token.latex?.drawing ?? token.range) }
        }
    }
}
