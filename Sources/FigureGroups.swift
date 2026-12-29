import AppKit

extension Block {
    // One editable record per figure, independent of how many PDF fragments
    // it occupies. Keep the image bytes in the exported PNGs.
    func archiveMarker(_ index: Int) throws -> String {
        var record = self
        for i in record.photos.indices { record.photos[i].png = Data() }
        let tag = try JSONEncoder().encode(record).base64EncodedString()
        return "\\MuXObject{\(index)}{\(tag)}%\n"
    }
}

extension FigurePart {
    init(_ b: Block) {
        self = b.photos.first ?? FigurePart(png: Data(), grid: b.grid)
        if b.grid == nil { originalWidth = width }
        originalFloat = b.floatSpec
        originalInline = b.inlineWidth
        originalPosition = b.position
        if !b.caption.isEmpty {
            if !caption.isEmpty {
                let runs = b.captionPieces(-1) + [CellRun(text: " · ", style: .caption(true))] + b.captionPieces(0)
                caption = runs.map(\.text).joined()
                captionRuns = runs
            } else {
                caption = b.caption
                captionRuns = b.captionRuns
            }
        }
        label = b.label.isEmpty ? nil : b.label
        aliases = b.aliases
    }
    func standalone(_ inherited: String?) -> Block {
        var b = Block(
            grid: grid, caption: caption, captionRuns: captionRuns, label: label ?? "", position: originalPosition,
            inlineWidth: originalInline, aliases: aliases, floatSpec: originalFloat ?? inherited)
        if grid == nil {
            b.photos = [Photo(id: id, png: png, width: originalWidth ?? 0.72)]
        }
        return b
    }
}

extension Block {
    mutating func collapseLastPart() {
        guard photos.count == 1 else {
            distribute()
            return
        }
        let p = photos[0]
        var only = p.standalone(floatSpec)
        if !caption.isEmpty {
            if only.caption.isEmpty {
                only.caption = caption
                only.captionRuns = captionRuns
            } else {
                only.setCaption(
                    captionPieces(-1) + [CellRun(text: " · ", style: .caption(false))] + only.captionPieces(-1), -1)
            }
        }
        var names = (label.isEmpty ? [] : [label]) + (aliases ?? []) + only.labels
        if !names.isEmpty { only.label = names.removeFirst() }
        only.aliases = names.isEmpty ? nil : names
        self = only
    }
    var individuals: [Block] {
        guard grouped else { return [self] }
        var result = photos.map { $0.standalone(floatSpec) }
        // When a group also has its own caption/label, carry them on the
        // first object. Existing references to individual parts stay valid.
        if !caption.isEmpty {
            var runs = captionPieces(-1)
            if !result[0].caption.isEmpty {
                runs += [CellRun(text: " · ", style: .caption(false))] + result[0].captionPieces(-1)
            }
            result[0].setCaption(runs, -1)
        }
        var names = result[0].labels
        if !label.isEmpty { names.insert(label, at: 0) }
        names += aliases ?? []
        result[0].label = names.first ?? ""
        result[0].aliases = names.count > 1 ? Array(names.dropFirst()) : nil
        return result
    }
    static func grouping(_ items: [Block]) -> Block? {
        let children = items.flatMap(\.individuals)
        guard (2...6).contains(children.count) else { return nil }
        var b = Block(photos: children.map(FigurePart.init), floatSpec: items.first?.floatSpec)
        let weights = children.map { $0.photos.first?.width ?? 1 }
        let sum = weights.reduce(0, +)
        // Reserve a small gutter and a minimum width for every component.
        let available = 0.96 - 0.08 * Double(children.count)
        for i in b.photos.indices { b.photos[i].width = 0.08 + available * weights[i] / sum }
        return b.valid ? b : nil
    }
}

extension Paper {
    func toggleGroup() {
        let items = picked
        let blocks = pickedBlocks
        guard items.count == blocks.count, let first = blocks.first else { return }
        if items.count == 1, first.grouped {
            let parts = first.individuals
            let value = NSMutableAttributedString()
            var ranges = [NSRange]()
            for part in parts {
                if value.length > 0 { value.append(NSAttributedString(string: "\n", attributes: Style.body.attrs)) }
                ranges.append(NSRange(location: items[0].location + value.length, length: 1))
                value.append(part.string)
            }
            replaceItems(items, with: value, name: "그룹 해제")
            selectItems(ranges)
        } else if let group = Block.grouping(blocks) {
            replaceItems(items, with: group.string, name: "그룹화")
        }
    }

    func applyFloat(_ spec: String) {
        guard Block.validFloat(spec), let storage = textStorage else { return }
        let items = picked.sorted { $0.location < $1.location }
        let blocks = pickedBlocks
        guard items.count == blocks.count, let first = items.first, let last = items.last else { return }
        let span = NSUnionRange(first, last)
        let value = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: span))
        for (r, original) in zip(items, blocks) {
            var b = original
            if let p = b.position, b.photos.count == 1, let m = layoutPDF?.metrics {
                let width =
                    (m.width - m.left - m.right - m.gap * Double(m.columns - 1)) * 72 / 25.4 / Double(m.columns)
                b.photos[0].width = max(0.08, min(1, p.width / max(1, width)))
            }
            b.floatSpec = spec
            b.inlineWidth = nil
            b.position = nil
            value.replaceCharacters(in: NSRange(location: r.location - span.location, length: 1), with: b.string)
        }
        replaceBoxText(span, value, selection: first, name: "LaTeX 배치")
        if items.count > 1 { selectItems(items) }
    }
}

extension Editor {
    func groupingAction() {
        paper.finishCell()
        let count = paper.picked.count
        let blocks = paper.pickedBlocks
        guard blocks.count == count, let first = blocks.first else { return }
        if count == 1 && !first.grouped {
            let menu = NSMenu()
            menu.addItem(withTitle: "함께 묶을 개체 선택", action: nil, keyEquivalent: "").isEnabled = false
            let focus = paper.picked[0]
            for (i, t) in paper.tokens.enumerated() where t.range != focus && t.block != nil {
                guard let b = t.block else { continue }
                let title = b.grid != nil ? "표" : b.grouped ? "그룹" : "그림"
                let page = paper.cells.indices.contains(i) ? "\(paper.cells[i].page+1)쪽  " : ""
                let detail = b.caption.isEmpty ? b.label : b.caption
                menu.option(page + title + "   " + String(detail.prefix(35))) {
                    self.paper.selectItems([focus, t.range])
                    self.groupingAction()
                }
            }
            menu.addItem(.separator())
            menu.option("파일에서 그림 추가…") {
                guard let photos = self.choosePhotos(true) else { return }
                guard let b = Block.grouping([first] + photos.map { Block(photos: [$0]) }) else {
                    self.showError(Problem("기존 개체와 합쳐 최대 6개까지 묶을 수 있습니다."))
                    return
                }
                self.paper.replaceItems([focus], with: b.string, name: "그룹화")
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 100, y: 38), in: inserts)
            return
        }
        guard count == 1 || blocks.flatMap(\.individuals).count <= 6 else {
            showError(Problem("한 그룹에 표와 그림을 합쳐 최대 6개까지 넣을 수 있습니다."))
            return
        }
        paper.toggleGroup()
    }
    func floatDialog() {
        paper.finishCell()
        guard let first = paper.pickedBlocks.first else { return }
        let alert = NSAlert()
        alert.messageText = "LaTeX 그림 배치"
        alert.informativeText =
            "허용할 위치를 모두 선택하세요. 적용하면 자유 배치와 글자처럼 취급이 해제되고, LaTeX가 한 쪽에 배치합니다. 세로로 긴 개체는 한 쪽에 맞춰 축소합니다."
        let view = NSStackView()
        view.orientation = .vertical
        view.alignment = .leading
        view.spacing = 9
        let titles = ["h    본문의 삽입 위치", "t    쪽 위쪽", "b    쪽 아래쪽", "p    개체 전용 쪽", "!    배치 제약 완화"]
        let options = Array("htbp!")
        let buttons = titles.enumerated().map { i, text in
            let check = NSButton(checkboxWithTitle: text, target: nil, action: nil)
            check.state = first.floatOptions.contains(options[i]) ? .on : .off
            view.addArrangedSubview(check)
            return check
        }
        view.frame.size = NSSize(width: 325, height: view.fittingSize.height)
        alert.accessoryView = view
        alert.addButton(withTitle: "적용")
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let spec = String(options.indices.compactMap { buttons[$0].state == .on ? options[$0] : nil })
        guard Block.validFloat(spec) else {
            showError(Problem("h, t, b, p 중 한 곳 이상을 선택하세요."))
            return
        }
        paper.applyFloat(spec)
    }
}
