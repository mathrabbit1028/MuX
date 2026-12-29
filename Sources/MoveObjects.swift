import AppKit

extension Paper {
    func blockFrame(_ k: Int) -> CGRect {
        let whole = convertCell(cells[k])
        if tokens[k].block?.photos.count == 1, let picture = pictureRect(k, 0) {
            return CGRect(x: picture.minX, y: whole.minY, width: picture.width, height: whole.height)
        }
        return whole
    }
    func placement(_ k: Int) -> Placement {
        if let p = tokens[k].block?.position { return p }
        let frame = blockFrame(k)
        let page = cells[k].page
        return Placement(
            page: page, x: (frame.minX - pages[page].minX) / zoom, y: (frame.minY - pages[page].minY) / zoom,
            width: frame.width / zoom)
    }
    func canvasBox(_ p: Placement, source: CGRect, photo: Bool) -> CGRect {
        let page = pages[min(p.page, pages.count - 1)]
        return CGRect(
            x: page.minX + p.x * zoom, y: page.minY + p.y * zoom, width: p.width * zoom,
            height: photo ? source.height * p.width * zoom / max(1, source.width) : source.height)
    }
    func bounded(_ p: Placement, source: CGRect, photo: Bool) -> Placement {
        var v = p
        let page = pages[min(p.page, pages.count - 1)]
        v.width = max(36, min(page.width / zoom, p.width))
        let size = canvasBox(v, source: source, photo: photo).size
        v.x = max(0, min(p.x, (page.width - size.width) / zoom))
        v.y = max(0, min(p.y, (page.height - size.height) / zoom))
        return v
    }
    func grip(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX - 25, y: r.minY - 4, width: 23, height: 23)
    }
    func startMoving(_ k: Int, _ point: CGPoint, resize: Bool = false) {
        var p = placement(k)
        if object?.inText == true,
            let r = blockAreas(k).first(where: { $0.union(grip($0)).insetBy(dx: -6, dy: -6).contains(point) }),
            let page = pages.firstIndex(where: { $0.intersects(r) })
        {
            p = Placement(
                page: page, x: max(0, (r.minX - pages[page].minX) / zoom),
                y: max(0, (r.minY - pages[page].minY) / zoom), width: r.width / zoom)
        }
        dragAction = .place(point, p, resize)
        NSCursor.closedHand.set()
    }
    func movePreview(
        _ point: CGPoint, _ start: CGPoint, _ original: Placement, _ resize: Bool, at k: Int, block: Block
    ) {
        guard pages.indices.contains(original.page) else { return }
        guard hypot(point.x - start.x, point.y - start.y) > 1 || dragPreview != nil else { return }
        let src = blockAreas(k).first(where: { pages[original.page].intersects($0) }) ?? blockFrame(k)
        var b = block
        var p = original
        if resize {
            p.width = max(
                block.grid == nil ? 42 : CGFloat(block.grid!.widths.count) * 28,
                original.width + (point.x - start.x) / zoom)
            p.width = min(p.width, pages[p.page].width / zoom - p.x)
        } else {
            p = moved(original, from: start, to: point)
        }
        if b.inText && resize {
            b.inlineWidth = max(28, p.width)
            dragPreview = b
            return
        }
        b.inlineWidth = nil
        b.position = bounded(p, source: src, photo: b.grid == nil)
        dragPreview = b
    }
    func nudge(_ code: UInt16, _ distance: CGFloat) {
        guard let k = selectedObject, cells.indices.contains(k), let b = object else { return }
        var v = placement(k)
        if code == 123 { v.x -= distance }
        if code == 124 { v.x += distance }
        if code == 125 { v.y += distance }
        if code == 126 { v.y -= distance }
        let dest = bounded(v, source: blockFrame(k), photo: b.grid == nil)
        changeBlock {
            $0.inlineWidth = nil
            $0.position = dest
        }
    }
    func drawMoving(_ k: Int) -> Bool {
        guard let b = object, let doc = layoutPDF, doc.tokens.indices.contains(k) else { return false }
        let target: Placement?
        if case .place = dragAction, let preview = dragPreview {
            if let width = preview.inlineWidth {
                let r = blockFrame(k)
                accentInk.setStroke()
                NSBezierPath(rect: CGRect(x: r.minX, y: r.minY, width: width * zoom, height: r.height)).stroke()
                hint("\(Int(width)) pt", x: r.minX + width * zoom, y: r.minY)
                return true
            }
            target = preview.position
        } else if b.position != doc.tokens[k].block?.position {
            target = b.position
        } else {
            return false
        }
        guard let pos = target else { return false }
        var page = cells[k].page
        if case .place(_, let original, _) = dragAction { page = original.page }
        guard pages.indices.contains(page) else { return false }
        let src = blockAreas(k).first(where: { pages[page].intersects($0) }) ?? blockFrame(k)
        return drawPlacement(pos, from: src, page: page, photo: b.grid == nil)
    }
    func drawPlacement(_ pos: Placement, from: CGRect, page: Int, photo: Bool) -> Bool {
        guard let ctx = NSGraphicsContext.current?.cgContext, !pages.isEmpty else { return false }
        let to = canvasBox(pos, source: from, photo: photo)
        ctx.saveGState()
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.84).cgColor)
        ctx.fill(from)
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 9, color: ink("2E2042", 0.23).cgColor)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(to)
        ctx.restoreGState()
        ctx.saveGState()
        ctx.clip(to: to)
        ctx.translateBy(x: to.minX, y: to.minY)
        ctx.scaleBy(x: to.width / max(1, from.width), y: to.height / max(1, from.height))
        ctx.translateBy(x: -from.minX, y: -from.minY)
        paintPage(page, ctx)
        ctx.restoreGState()
        accentInk.setStroke()
        let border = NSBezierPath(rect: to)
        border.lineWidth = 1.5
        border.stroke()
        hint("\(Int(pos.x)) · \(Int(pos.y))", x: to.midX, y: to.minY)
        return true
    }
    func outline(_ k: Int, _ block: Block) {
        for r in blockAreas(k) {
            let border = NSBezierPath(rect: r.insetBy(dx: -1.4, dy: -1.4))
            accentInk.withAlphaComponent(0.8).setStroke()
            border.lineWidth = 1.2
            border.stroke()
            drawGrip(r)
            if block.grid != nil || block.photos.count > 1 {
                NSColor.white.setFill()
                handle(r).insetBy(dx: -2, dy: -2).fill()
                accentInk.setFill()
                NSBezierPath(roundedRect: handle(r), xRadius: 2, yRadius: 2).fill()
            }
        }
    }
    func drawGrip(_ r: CGRect) {
        let box = grip(r)
        accentInk.setFill()
        NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
        NSColor.white.setFill()
        for dx in [8, 14] {
            for dy in [6, 11, 16] {
                NSBezierPath(
                    ovalIn: CGRect(
                        x: box.minX + CGFloat(dx) - 1.25, y: box.minY + CGFloat(dy) - 1.25, width: 2.5, height: 2.5)
                ).fill()
            }
        }
    }
    // Page-sized bitmap cache, discarded on a new typeset or zoom.
    // PDF export always uses the original PDF bytes.
    func paintPage(_ index: Int, _ ctx: CGContext) {
        guard pages.indices.contains(index), let pdf = layoutPDF?.pdf.page(at: index + 1) else { return }
        let frame = pages[index]
        let scale = min(window?.backingScaleFactor ?? 2, 3600 / max(frame.width, frame.height))
        let w = Int(ceil(frame.width * scale))
        let h = Int(ceil(frame.height * scale))
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: frame)
        ctx.translateBy(x: frame.minX, y: frame.maxY)
        ctx.scaleBy(x: zoom, y: -zoom)
        if rasters[index]?.width != w || rasters[index]?.height != h {
            if let c = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            {
                c.scaleBy(x: zoom * scale, y: zoom * scale)
                c.drawPDFPage(pdf)
                if rasters.count >= 3, let far = rasters.keys.max(by: { abs($0 - index) < abs($1 - index) }) {
                    rasters[far] = nil
                }
                rasters[index] = c.makeImage()
            }
        }
        if let bitmap = rasters[index] {
            ctx.draw(
                bitmap,
                in: CGRect(x: 0, y: 0, width: CGFloat(w) / (zoom * scale), height: CGFloat(h) / (zoom * scale)))
        } else {
            ctx.drawPDFPage(pdf)
        }
    }
}
extension Editor {
    func positionDialog() {
        paper.finishCell()
        guard let k = paper.selectedObject, let b = paper.object else { return }
        var p = paper.placement(k)
        let measure: (CGFloat) -> String = { String(format: "%.1f", $0) }
        guard
            let a = fields(
                "페이지에서 위치 지정", "각 페이지의 왼쪽 위가 기준점입니다. 단위는 PDF 포인트입니다. 화살표 키로 1pt씩, ⇧와 함께 누르면 10pt씩 움직입니다.",
                [
                    ("페이지", String(p.page + 1)), ("가로 X", measure(p.x)), ("세로 Y", measure(p.y)),
                    ("너비", measure(p.width)),
                ])
        else { return }
        guard let index = Int(a[0]), index > 0, index <= paper.pages.count + 1, let x = Double(a[1]),
            let y = Double(a[2]), let w = Double(a[3]), x.isFinite, y.isFinite, w.isFinite, w >= 36
        else {
            showError(Problem("현재 페이지 또는 바로 다음 페이지와 36pt 이상의 너비를 입력하세요."))
            return
        }
        p.page = index - 1
        p.x = x
        p.y = y
        p.width = w
        let final = paper.bounded(p, source: paper.blockFrame(k), photo: b.grid == nil)
        paper.changeBlock {
            $0.inlineWidth = nil
            $0.position = final
        }
    }
}
