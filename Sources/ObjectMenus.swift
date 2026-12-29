import AppKit

// An edge is shared by both neighbours. A missing set means the classic full grid.
enum GridBorder: String, CaseIterable {
    case all = "모든 테두리"
    case none = "테두리 없음"
    case outer = "바깥쪽만"
    case inner = "안쪽만"
    case top = "위쪽"
    case bottom = "아래쪽"
    case left = "왼쪽"
    case right = "오른쪽"
}
extension Grid {
    func horizontal(_ row: Int, _ col: Int) -> Bool {
        if row > 0 && row < values.count && region(row - 1, col).bottom >= row { return false }
        return hiddenRules?.contains("h\(row).\(col)") != true
    }
    func vertical(_ row: Int, _ col: Int) -> Bool {
        hiddenRules?.contains("v\(row).\(col)") != true
    }
    mutating func border(_ choice: GridBorder, in span: Span) {
        var hidden = hiddenRules ?? []
        func apply(_ key: String, _ side: GridBorder?) {
            let on: Bool
            switch choice {
            case .all: on = true
            case .none: on = false
            case .outer: on = side != nil
            case .inner: on = side == nil
            default:
                guard choice == side else { return }
                on = hidden.contains(key)
            }
            if on { hidden.remove(key) } else { hidden.insert(key) }
        }
        for r in span.r...span.bottom + 1 {
            for c in span.c...span.right {
                apply("h\(r).\(c)", r == span.r ? .top : r > span.bottom ? .bottom : nil)
            }
        }
        for r in span.r...span.bottom {
            for c in span.c...span.right + 1 {
                apply("v\(r).\(c)", c == span.c ? .left : c > span.right ? .right : nil)
            }
        }
        hiddenRules = hidden.isEmpty ? nil : hidden
    }
}

private final class MenuAction: NSMenuItem {
    let perform: () -> Void
    init(_ title: String, _ enabled: Bool, _ execute: @escaping () -> Void) {
        perform = execute
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
        isEnabled = enabled
    }
    required init(coder: NSCoder) { fatalError() }
    @objc func run() { perform() }
}
extension NSMenu {
    @discardableResult func option(_ title: String, enabled: Bool = true, _ execute: @escaping () -> Void)
        -> NSMenuItem
    {
        autoenablesItems = false
        let item = MenuAction(title, enabled, execute)
        addItem(item)
        return item
    }
    func branch(_ title: String, _ menu: NSMenu) {
        addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
    }
}

extension Editor {
    func boxBorderMenu() -> NSMenu {
        let menu = NSMenu()
        guard let pair = paper.activeTextBox, let group = paper.boxGroup(pair) else { return menu }
        if group.borders.count > 1 {
            for i in group.borders.indices {
                let title = i == 0 ? "바깥 테두리" : i == group.borders.count - 1 ? "안쪽 테두리" : "\(i+1)번째 테두리"
                menu.branch(title, borderChoices(pair, layer: i))
            }
        } else {
            let choices = borderChoices(pair, layer: 0)
            for item in choices.items {
                choices.removeItem(item)
                menu.addItem(item)
            }
        }
        if group.layers.contains(where: { paper.tokens[$0].style.frameEdit != nil }) {
            menu.addItem(.separator())
            menu.option("원래 크기와 테두리로 복원") { self.paper.resetImportedBox() }
        }
        return menu
    }
    func borderChoices(_ pair: EnvironmentPair, layer: Int) -> NSMenu {
        let menu = NSMenu()
        let spec = paper.boxSpec(pair, layer: layer)
        for (name, width) in [("테두리 없음", 0.0), ("가는 선", 0.4), ("보통", 0.7), ("굵은 선", 1.5), ("아주 굵은 선", 3.0)] {
            let item = menu.option(name) { self.modifyBox(layer: layer) { $0.line = width } }
            if spec?.line == CGFloat(width) { item.state = .on }
        }
        menu.addItem(.separator())
        for (name, hex) in [
            ("먹색", "263D44"), ("검정", "000000"), ("회색", "839399"), ("청록", "107C73"), ("파랑", "205FCC"),
            ("빨강", "C23439"),
        ] {
            let item = menu.option(name) {
                self.modifyBox(layer: layer) {
                    $0.color = hex
                    if $0.line == 0 { $0.line = 0.7 }
                }
            }
            if spec?.color == hex { item.state = .on }
            item.image = NSImage(size: NSSize(width: 16, height: 14), flipped: false) { rect in
                ink(hex).setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3).fill()
                return true
            }
        }
        return menu
    }
    func objectActions() -> NSMenu? {
        let menu = NSMenu()
        let items = paper.picked
        if items.count > 1 || paper.object != nil || paper.activeTextBox != nil {
            menu.option("복사") { self.paper.copy(nil) }
            menu.option("오려두기") { self.paper.cut(nil) }
            menu.option("붙여넣기") { self.paper.paste(nil) }
            menu.addItem(.separator())
            if !items.isEmpty && paper.pickedBlocks.count == items.count {
                let grouped = items.count == 1 && paper.object?.grouped == true
                let group = menu.option(grouped ? "그룹 해제" : "그룹화") { self.groupingAction() }
                group.state = grouped ? .on : .off
                menu.option("LaTeX 배치 (htbp)…") { self.floatDialog() }
                menu.addItem(.separator())
            }
            if items.count > 1 {
                menu.option("선택한 개체 삭제") { self.paper.deletePicked() }
                return menu
            }
            let item = menu.option("글자처럼 취급") { self.toggleObjectFlow() }
            item.state = paper.treatsAsText ? .on : .off
            if paper.object?.position != nil {
                let reserve = menu.option("원래 자리 유지") { self.paper.changeBlock { $0.position?.reserve.toggle() } }
                reserve.state = paper.object?.position?.reserve == true ? .on : .off
            } else if let pair = paper.activeTextBox, var p = pair.start.style.frameEdit?.position {
                let reserve = menu.option("원래 자리 유지") {
                    p.reserve.toggle()
                    self.paper.setBoxPlacement(pair, position: p)
                }
                reserve.state = p.reserve ? .on : .off
            }
            menu.addItem(.separator())
        }
        if let b = paper.object, let k = paper.selectedObject {
            if let grid = b.grid {
                let span = paper.selectedSpan
                let one = grid.region(span.r, span.c) == span
                menu.option("셀 편집", enabled: one) { self.paper.startCell() }
                menu.branch("셀 배경색", paletteMenu(true, cell: true))
                let borders = NSMenu()
                for mode in GridBorder.allCases {
                    borders.option(mode.rawValue) { self.paper.changeBlock { $0.grid?.border(mode, in: span) } }
                }
                menu.branch("테두리", borders)
                menu.addItem(.separator())
                menu.option("셀 병합", enabled: !one) { self.merge(false) }
                menu.option("셀 분리", enabled: grid.merges.contains { $0.overlaps(span) }) { self.merge(true) }
                menu.option("마지막 행 추가", enabled: grid.values.count < Grid.rowLimit) { self.appendRow() }
            } else {
                let i = paper.photoIndex
                func group(_ name: String, _ tag: Int, _ enabled: Bool) {
                    let item = menu.addItem(withTitle: name, action: #selector(groupAction(_:)), keyEquivalent: "")
                    item.target = self
                    item.tag = tag
                    item.isEnabled = enabled
                }
                group("다음 그림과 그룹화", 1, paper.adjacentFigure(k) != nil)
                group("파일에서 그림 추가 후 그룹화…", 0, b.photos.count < 6)
                group("그룹에서 빼내기", 4, b.photos.count > 1)
                group("왼쪽으로 보내기", 2, i > 0)
                group("오른쪽으로 보내기", 3, i + 1 < b.photos.count)
                menu.addItem(.separator())
                if b.photos.indices.contains(i), b.photos[i].grid != nil {
                    menu.option("셀 편집") { self.paper.startCell() }
                } else {
                    menu.option("그림 교체…") { self.replacePhoto() }
                }
                menu.option("그림 크기…") {
                    if b.position != nil && b.photos.count == 1 { self.positionDialog() } else { self.sizeDialog() }
                }
            }
            menu.addItem(.separator())
            menu.option("위치와 너비…") { self.positionDialog() }
            menu.option("캡션 편집") { self.captionDialog() }
            menu.option("라벨…") { self.labelDialog() }
            menu.addItem(.separator())
            if b.grid != nil {
                menu.option("표 삭제") { self.deleteBlock() }
            } else if b.grouped {
                menu.option("선택한 항목 삭제") { self.deletePhoto() }
                menu.option("그룹 삭제") { self.deleteBlock() }
            } else {
                menu.option("그림 삭제") { self.deletePhoto() }
            }
        } else if paper.activeTextBox != nil {
            menu.branch("글상자 테두리", boxBorderMenu())
            menu.option("글상자 위치…") { self.boxPositionDialog() }
            menu.option("글상자 크기…") { self.boxSizeDialog() }
            menu.option("상자 해제 · 글자 유지") { self.paper.unwrapBox() }
            menu.option("글상자 삭제") { self.paper.deleteBox() }
        } else {
            return nil
        }
        return menu
    }
}

extension Paper {
    func contextMenu(at point: NSPoint) -> NSMenu? {
        if picks.count > 1, let item = itemAt(point), picks.contains(item) { return objectMenu?() }
        picks = []
        let blocks = tokens.indices.reversed().filter { tokens[$0].block != nil }
        let order =
            blocks.filter { tokens[$0].block?.position != nil }
            + blocks.filter { tokens[$0].block?.position == nil }
        for k in order {
            guard cells.indices.contains(k), let block = tokens[k].block, matchingLayout(k) != nil else { continue }
            if let grid = block.grid {
                guard let span = gridHit(point, k, grid) else { continue }
                if selectedObject != k || !selectedSpan.contains(span) { selectedSpan = span }
            } else {
                guard
                    let photo = block.photos.indices.first(where: {
                        pictureRects(k, $0).contains(where: { $0.contains(point) })
                    })
                else { continue }
                photoIndex = photo
                if let g = block.photos[photo].grid {
                    selectedSpan = gridHit(point, k, g) ?? Span(0, 0)
                }
            }
            finishCell()
            window?.makeFirstResponder(self)
            dragAction = nil
            anchor = tokens[k].start
            setSelectedRange(tokens[k].range)
            selection()
            return objectMenu?()
        }
        if let (pair, _) = measuredBoxes().first(where: { $0.1.insetBy(dx: -3, dy: -3).contains(point) }) {
            finishCell()
            if activeTextBox?.start.range != pair.start.range {
                moveTo(boxGroup(pair)?.body.location ?? pair.start.end)
            }
            return objectMenu?()
        }
        return nil
    }
}
