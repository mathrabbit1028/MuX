import AppKit

enum DragAction {
    case place(CGPoint, Placement, Bool)
    case select(Span)
    case column(Int)
    case photo(Int, CGFloat)
}

extension Paper {
    var selectedObject: Int? {
        let r = selectedRange()
        guard r.length == 1 else { return nil }
        return tokens.firstIndex { $0.start == r.location && $0.block != nil }
    }
    var object: Block? { selectedObject.flatMap { tokens[$0].block } }
    func replaceBlock(_ block: Block, at range: NSRange? = nil) {
        guard block.valid, let storage = textStorage else {
            NSSound.beep()
            return
        }
        let r = range ?? selectedRange()
        guard NSMaxRange(r) <= storage.length else { return }
        let value = NSMutableAttributedString(attributedString: block.string)
        if NSMaxRange(r) == storage.length && range == nil && object == nil {
            value.append(NSAttributedString(string: "\n", attributes: Style().attrs))
        }
        breakUndoCoalescing()
        guard shouldChangeText(in: r, replacementString: value.string) else { return }
        storage.replaceCharacters(in: r, with: value)
        editingMath = nil
        setSelectedRange(NSRange(location: r.location, length: 1))
        anchor = r.location
        typingAttributes = Style().attrs
        didChangeText()
        selection()
    }
    func changeBlock(_ edit: (inout Block) -> Void) {
        guard var b = object else { return }
        edit(&b)
        if b != object { replaceBlock(b, at: selectedRange()) }
    }
    func matchingLayout(_ k: Int) -> Layout? {
        guard let doc = layoutPDF, doc.tokens.indices.contains(k), tokens.indices.contains(k),
            doc.tokens[k] == tokens[k]
                || (doc.tokens[k].block != nil && tokens[k].block != nil && doc.tokens[k].start == tokens[k].start)
                || (doc.tokens[k].block?.grid != nil && tokens[k].block?.grid != nil
                    && doc.tokens[k].start == tokens[k].start)
        else { return nil }
        return doc
    }
    func blockAreas(_ k: Int) -> [CGRect] {
        if let pieces = matchingLayout(k)?.fragments[k], tokens[k].block != nil {
            return pieces.map(convertCell)
        }
        return [blockFrame(k)]
    }
    var activeGrid: Grid? {
        guard let b = object else { return nil }
        return b.grid ?? (b.photos.indices.contains(photoIndex) ? b.photos[photoIndex].grid : nil)
    }
    func changeGrid(_ edit: (inout Grid) -> Void) {
        guard var grid = activeGrid else { return }
        edit(&grid)
        changeBlock { b in
            if b.grid != nil {
                b.grid = grid
            } else if b.photos.indices.contains(photoIndex) {
                b.photos[photoIndex].grid = grid
            }
        }
    }
    func rowBase(_ k: Int) -> Int {
        tokens[k].block?.grid == nil ? (photoIndex + 1) * 1000 : 0
    }
    func tableRects(_ k: Int, _ grid: Grid, _ span: Span) -> [CGRect] {
        guard let rows = matchingLayout(k)?.tableRows[k], grid.values.indices.contains(span.bottom),
            grid.widths.indices.contains(span.right)
        else { return [] }
        var rects = [CGRect]()
        for row in span.r...span.bottom {
            guard let cell = rows[row + rowBase(k)] else { continue }
            let whole = convertCell(cell)
            let x = whole.minX + grid.edge(span.c) * whole.width
            let width = (grid.edge(span.right + 1) - grid.edge(span.c)) * whole.width
            let r = CGRect(x: x, y: whole.minY, width: width, height: whole.height)
            if let previous = rects.last, abs(previous.maxY - r.minY) < 1 && abs(previous.minX - r.minX) < 1 {
                rects[rects.count - 1] = previous.union(r)
            } else {
                rects.append(r)
            }
        }
        return rects
    }
    func tableRect(_ k: Int, _ grid: Grid, _ span: Span) -> CGRect? {
        tableRects(k, grid, span).first
    }
    func gridHit(_ point: NSPoint, _ k: Int, _ grid: Grid) -> Span? {
        guard let rows = matchingLayout(k)?.tableRows[k] else { return nil }
        for row in grid.values.indices {
            guard let cell = rows[row + rowBase(k)] else { continue }
            let r = convertCell(cell)
            guard r.insetBy(dx: -1, dy: 0).contains(point) else { continue }
            let fraction = (point.x - r.minX) / r.width
            let col = grid.widths.indices.first(where: { fraction < grid.edge($0 + 1) }) ?? grid.widths.count - 1
            return grid.region(row, col)
        }
        return nil
    }
    func pictureRects(_ k: Int, _ i: Int) -> [CGRect] {
        guard let layout = matchingLayout(k), let cell = layout.imageCells[k]?[i] else { return [] }
        return (layout.imageSlices[k]?[i] ?? [cell]).map(convertCell)
    }
    func pictureRect(_ k: Int, _ i: Int) -> CGRect? {
        pictureRects(k, i).first
    }
    func handle(_ r: CGRect) -> CGRect { CGRect(x: r.maxX - 6, y: r.maxY - 6, width: 12, height: 12) }
    func objectMouse(_ point: NSPoint, _ event: NSEvent) -> Bool {
        dragAction = nil
        dragPreview = nil
        let candidates = tokens.indices.reversed().filter { tokens[$0].block != nil }
        let ordered =
            candidates.filter { tokens[$0].block?.position != nil }
            + candidates.filter { tokens[$0].block?.position == nil }
        for k in ordered {
            let t = tokens[k]
            guard let b = t.block, matchingLayout(k) != nil else { continue }
            let frames = blockAreas(k)
            let frame =
                frames.first(where: { $0.insetBy(dx: -7, dy: -7).contains(point) || grip($0).contains(point) })
                ?? blockFrame(k)
            let rect = frame
            let knob =
                (selectedObject == k || hoverBlock == k) && grip(frame).insetBy(dx: -3, dy: -3).contains(point)
            let corner =
                selectedObject == k && (b.grid != nil || b.photos.count > 1)
                && handle(frame).insetBy(dx: -3, dy: -3).contains(point)
            let hit = captionTargets(k).first { $0.1.contains(point) }?.0
            guard hit != nil || knob || corner || frame.insetBy(dx: -6, dy: -6).contains(point) else { continue }
            let already = selectedObject == k
            if !already {
                selectedSpan = Span(0, 0)
                photoIndex = 0
            }
            anchor = t.start
            setSelectedRange(t.range)
            if knob || corner || event.modifierFlags.contains(.option)
                || (b.grid != nil && abs(point.y - frame.minY) < 3.5)
            {
                startMoving(k, point, resize: corner)
                selection()
                return true
            }
            if let hit {
                if event.clickCount == 2, let area = captionTargets(k).first(where: { $0.0 == hit })?.1 {
                    editObjectSource(ObjectCommand(kind: .caption, part: hit), at: k, rect: area)
                } else { startCaption(hit) }
                return true
            }
            if let grid = b.grid {
                if let cell = gridHit(point, k, grid) {
                    for col in 1..<grid.widths.count
                    where abs(point.x - rect.minX - grid.edge(col) * rect.width) < 5 {
                        if grid.region(cell.r, col - 1) != grid.region(cell.r, col) {
                            dragAction = .column(col)
                            dragPreview = b
                            NSCursor.resizeLeftRight.set()
                            selection()
                            return true
                        }
                    }
                    if event.modifierFlags.contains(.shift) && already {
                        selectedSpan = grid.expand(Span(selectedSpan.r, selectedSpan.c, cell.r, cell.c))
                    } else {
                        selectedSpan = cell
                    }
                    if event.clickCount >= 2 { startCell() } else { dragAction = .select(cell) }
                } else if event.clickCount >= 2 {
                    editCaption?()
                }
            } else {
                var hitPhoto = false
                for i in b.photos.indices {
                    guard let r = pictureRects(k, i).first(where: { $0.insetBy(dx: -8, dy: -8).contains(point) })
                    else { continue }
                    photoIndex = i
                    hitPhoto = true
                    if handle(r).insetBy(dx: -4, dy: -4).contains(point) || abs(point.x - r.maxX) < 5 {
                        if b.position != nil && b.photos.count == 1 {
                            startMoving(k, point, resize: true)
                        } else {
                            dragAction = .photo(i, point.x)
                            dragPreview = b
                        }
                        NSCursor.resizeLeftRight.set()
                    } else if let g = b.photos[i].grid, let span = gridHit(point, k, g) {
                        selectedSpan = span
                        if event.clickCount >= 2 { startCell() }
                    } else if event.clickCount == 2 && b.photos[i].grid == nil {
                        editObjectSource(ObjectCommand(kind: .graphic, part: i), at: k, rect: r)
                    }
                    break
                }
                if !hitPhoto && event.clickCount >= 2 { editCaption?() }
                if dragAction == nil && event.clickCount < 2 { startMoving(k, point) }
            }
            selection()
            return true
        }
        return false
    }
    func objectDrag(_ point: NSPoint) -> Bool {
        guard let action = dragAction, let k = selectedObject, var b = object else { return false }
        let rect = blockAreas(k).first(where: { $0.minY <= point.y && point.y <= $0.maxY }) ?? convertCell(cells[k])
        switch action {
        case .place(let start, let initial, let resize): movePreview(point, start, initial, resize, at: k, block: b)
        case .select(let first):
            if let grid = b.grid, let next = gridHit(point, k, grid) {
                selectedSpan = grid.expand(Span(first.r, first.c, next.r, next.c))
                selectionChanged?()
            }
        case .column(let col):
            b.grid?.move(col, to: (point.x - rect.minX) / rect.width)
            dragPreview = b
        case .photo(let i, let x):
            if b.photos.indices.contains(i) {
                if b.inText && b.photos.count == 1 {
                    b.inlineWidth = min(2000, max(28, (rect.width + point.x - x) / zoom))
                } else {
                    let value = b.photos[i].width + (point.x - x) / rect.width
                    b.resize(i, value)
                }
                dragPreview = b
            }
        }
        needsDisplay = true
        return true
    }
    func objectUp() {
        let preview = dragPreview
        dragAction = nil
        dragPreview = nil
        if let preview, object != nil, preview != object { changeBlock { $0 = preview } }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }
    func objectCursors() {
        for (k, t) in tokens.enumerated() where t.block != nil {
            for (_, r) in captionTargets(k) { addCursorRect(r, cursor: .iBeam) }
            for frame in blockAreas(k) {
                addCursorRect(grip(frame), cursor: .openHand)
                if let grid = t.block?.grid {
                    addCursorRect(
                        CGRect(x: frame.minX, y: frame.minY - 3, width: frame.width, height: 6), cursor: .openHand)
                    for col in 1..<grid.widths.count {
                        addCursorRect(
                            CGRect(
                                x: frame.minX + grid.edge(col) * frame.width - 4, y: frame.minY, width: 8,
                                height: frame.height), cursor: .resizeLeftRight)
                    }
                }
            }
            for i in t.block!.photos.indices {
                for r in pictureRects(k, i) {
                    addCursorRect(r, cursor: .openHand)
                    addCursorRect(handle(r).insetBy(dx: -4, dy: -4), cursor: .resizeLeftRight)
                }
            }
        }
    }
    func drawObject() {
        guard let k = selectedObject, let b = object, matchingLayout(k) != nil else { return }
        let rect = convertCell(cells[k])
        if drawMoving(k) || cellInput?.captionIndex != nil { return }
        outline(k, b)
        func stroke(_ r: CGRect) {
            accentInk.setStroke()
            let p = NSBezierPath(rect: r)
            p.lineWidth = 1.6
            p.stroke()
        }
        if let grid = b.grid {
            for r in tableRects(k, grid, selectedSpan) {
                accentInk.withAlphaComponent(0.12).setFill()
                r.fill()
                stroke(r)
            }
            if case .column(let i) = dragAction, let g = dragPreview?.grid {
                for r in blockAreas(k) {
                    accentInk.setFill()
                    CGRect(x: r.minX + g.edge(i) * r.width - 1, y: r.minY, width: 2, height: r.height).fill()
                    hint("\(Int(g.widths[i-1]*r.width/zoom)) pt", x: r.minX + g.edge(i) * r.width, y: r.minY)
                }
            }
        } else {
            if let g = activeGrid, let cell = tableRect(k, g, selectedSpan) {
                accentInk.withAlphaComponent(0.13).setFill()
                cell.fill()
                stroke(cell)
            }
            for r in pictureRects(k, photoIndex) {
                var box = r
                if let photo = dragPreview?.photos[photoIndex] {
                    let width =
                        (b.inText && b.photos.count == 1)
                        ? (dragPreview?.inlineWidth ?? 0) * zoom : photo.width * rect.width
                    box.size = CGSize(width: width, height: r.height * width / r.width)
                    accentInk.withAlphaComponent(0.1).setFill()
                    box.fill()
                    hint("\(Int((photo.width*100).rounded()))%", x: box.maxX, y: box.minY)
                }
                stroke(box)
                NSColor.white.setFill()
                handle(box).insetBy(dx: -2, dy: -2).fill()
                accentInk.setFill()
                NSBezierPath(roundedRect: handle(box), xRadius: 2, yRadius: 2).fill()
            }
        }
    }
    func hint(_ s: String, x: CGFloat, y: CGFloat) {
        let r = CGRect(x: x - 33, y: y - 27, width: 66, height: 23)
        accentInk.setFill()
        NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 12, weight: .medium),
        ]
        (s as NSString).draw(
            at: NSPoint(x: x - (s as NSString).size(withAttributes: attrs).width / 2, y: r.minY + 4),
            withAttributes: attrs)
    }
}
