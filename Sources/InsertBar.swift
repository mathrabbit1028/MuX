import AppKit
import UniformTypeIdentifiers

extension Editor {
    func buildInsertBar() {
        inserts.put(Panel(edge), 0, 38, 5000, 1)
        inserts.put(contextTools, 0, 0, 925, 38)
        syncObjects()
    }
    @objc func selectToolTab(_ sender: NSSegmentedControl) {
        toolTab = sender.selectedSegment
        syncObjects()
        window.makeFirstResponder(paper)
    }
    func syncObjects() {
        guard contextTools.superview != nil else { return }
        let block = paper.object
        let command = paper.selectedCommand
        let box = paper.activeTextBox
        if toolbarBox != box?.start.start {
            toolbarBox = box?.start.start
            if box != nil { toolTab = 0 }
        }
        if let g = paper.activeGrid,
            !g.values.indices.contains(paper.selectedSpan.bottom)
                || !g.widths.indices.contains(paper.selectedSpan.right)
        {
            paper.selectedSpan = Span(0, 0)
        }
        if let b = block, !b.photos.indices.contains(paper.photoIndex) { paper.photoIndex = 0 }
        let key =
            String(toolTab) + (paper.bandEditor?.model.title ?? "")
            + (block == nil ? "insert" : (block?.grid != nil ? "table" : "figure"))
            + (block?.position == nil ? "" : block?.position?.reserve == true ? "-reserved" : "-floating")
            + (paper.cellInput == nil ? "" : "-cell")
            + (paper.commandInput == nil ? "" : "-command-source")
            + (paper.cellInput?.captionIndex.map { "-caption\($0)" } ?? "")
            + (settings.imported == nil ? "" : "-tex")
            + (box.map { "-box" + $0.start.text } ?? "")
            + (command.map { "-cmd" + $0.text } ?? "")
        fillButton?.swatch(block?.grid?.decoration(paper.selectedSpan.r, paper.selectedSpan.c).fill ?? "")
        let detail = box.flatMap { paper.boxSpec($0) }.map { "\($0.width)x\($0.height)" } ?? ""
        let selected = paper.picked
        let multiple = selected.count > 1
        let selectedBlocks = multiple ? paper.pickedBlocks : []
        let allFigures = multiple && selectedBlocks.count == selected.count
        let mode =
            block.map {
                ($0.grouped ? "group" : "single") + ($0.isFloat ? $0.floatOptions : "-")
                    + (($0.photos.indices.contains(paper.photoIndex) && $0.photos[paper.photoIndex].grid != nil)
                        ? "gridpart" : "")
            } ?? ""
        let fullKey =
            key + detail + (settings.bibliography?.name ?? "") + (paper.treatsAsText ? "-inline" : "") + mode
            + "\(selected.count)-\(allFigures)"
        guard fullKey != contextKey else { return }
        contextKey = fullKey
        contextTools.subviews.forEach { $0.removeFromSuperview() }
        var x: CGFloat = 13
        @discardableResult func add(
            _ icon: String, _ title: String, _ width: CGFloat, _ tip: String, _ action: @escaping () -> Void
        ) -> Tool {
            let b = contextTools.put(Tool(icon, tip, title, action: action), x, 4, width, 30)
            x += width + 3
            return b
        }
        func divider() {
            contextTools.put(Panel(edge), x + 4, 9, 1, 20)
            x += 13
        }
        func badge(_ s: String, _ width: CGFloat) {
            let tag = contextTools.put(label(s, 12, .semibold, accentInk), x + 4, 11, width, 18)
            tag.alignment = .center
            x += width + 10
        }
        if let field = paper.commandInput {
            badge("LaTeX 명령 편집", 114)
            divider()
            add("xmark", "취소", 68, "원래 내용으로 복구  Esc") { [weak field] in field?.finish(false) }
            add("checkmark", "적용", 72, "명령 적용  Return") { [weak field] in field?.finish(true) }.strong = true
            help.stringValue = "Return 적용    ⇧Return 줄 바꿈    Esc 취소"
            return
        }
        if let strip = paper.bandEditor {
            badge(strip.model.title, 124)
            divider()
            add("number", "쪽 번호", 80, "현재 쪽 번호 삽입") { [weak strip] in strip?.addField("thepage") }
            add("calendar", "날짜", 68, "자동으로 바뀌는 오늘 날짜 삽입") { [weak strip] in strip?.addField("today") }
            if strip.model.exam {
                add("doc.on.doc", "전체 쪽 수", 100, "전체 쪽 수 삽입") { [weak strip] in strip?.addField("numpages") }
                add("sum", "총점", 68, "총점 삽입") { [weak strip] in strip?.addField("numpoints") }
            }
            divider()
            add("xmark", "취소", 68, "이번 편집 취소  Esc") { [weak strip] in strip?.finish(false) }
            add("checkmark", "완료", 73, "편집 완료  ⌘Return") { [weak strip] in strip?.finish(true) }.strong = true
            help.stringValue = "Tab 칸 이동    ⌘Return 완료    Esc 취소"
            return
        }
        func groupTools(_ group: Block?) {
            let on = group?.grouped == true
            add("rectangle.3.group", "그룹화", 82, on ? "그룹 해제" : "선택한 그림과 표를 그룹화") { self.groupingAction() }
                .selected = on
            let caption = group?.isFloat == true ? group!.floatOptions : "htbp"
            add("arrow.up.and.down.text.horizontal", caption, 77, "LaTeX 배치 위치 선택 (h, t, b, p)") {
                self.floatDialog()
            }.selected = group?.isFloat == true
        }
        if multiple {
            badge("\(selected.count)개 선택", 78)
            if allFigures {
                groupTools(nil)
                divider()
            }
            add("doc.on.doc", "복사", 69, "Ctrl+C 또는 ⌘C") { self.paper.copy(nil) }
            add("scissors", "오리기", 80, "Ctrl+X 또는 ⌘X") { self.paper.cut(nil) }
            add("doc.on.clipboard", "붙여넣기", 94, "Ctrl+V 또는 ⌘V") { self.paper.paste(nil) }
            add("trash", "삭제", 66, "선택한 개체 삭제") { self.paper.deletePicked() }
            add("xmark", "해제", 65, "선택 해제  Esc") { self.paper.moveTo(NSMaxRange(self.paper.selectedRange())) }
            help.stringValue = "⇧ 또는 ⌘ 클릭으로 개체 추가·제외"
            return
        }
        if let token = command {
            badge(token.latex?.environment == nil ? "LaTeX" : (token.latex?.shortTitle ?? "환경"), 65)
            let source = contextTools.put(label(token.text, 12.5, .medium, dark), x + 5, 10, 485, 19)
            source.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
            source.toolTip = token.text
            x += 500
            divider()
            add("pencil", "편집", 64, "선택한 명령 편집  Return") {
                _ = self.paper.handleCommandKey(36, self.paper.selectedRange())
            }
            let paired = token.latex?.edge != nil || token.latex?.boxEdge != nil && token.latex?.environment != nil
            add(
                paired ? "text.badge.minus" : "trash", paired ? "환경 해제" : "삭제", paired ? 94 : 64,
                paired ? "본문을 유지하고 시작과 끝 명령 해제  Delete" : "선택한 명령 삭제  Delete"
            ) {
                if let t = self.paper.selectedCommand { self.paper.removeCommand(t.range) }
            }
            help.stringValue =
                paired ? "Return 환경 편집    Delete 본문을 유지하고 환경 해제" : "Return 편집    Delete 삭제    Esc 선택 해제"
            return
        }
        if block == nil {
            let tabs = NSSegmentedControl(
                labels: [box == nil ? "삽입" : "글상자", "참조", "인용"],
                trackingMode: .selectOne, target: self, action: #selector(selectToolTab(_:)))
            tabs.selectedSegment = toolTab
            tabs.segmentStyle = .rounded
            tabs.setAccessibilityLabel("편집 도구")
            contextTools.put(tabs, x, 5, 200, 28)
            x += 209
            divider()
            if toolTab == 2 {
                add("quote.opening", "인용", 76, "문헌을 골라 커서 위치에 인용 삽입  ⌘K") { self.cite() }
                add("books.vertical", "인용 자료 수정", 133, "이 문서의 BibTeX 자료 편집 또는 교체") { self.editBibliography() }
                divider()
                let name = settings.bibliography?.name ?? "references.bib"
                let file = contextTools.put(label(name, 12, .regular, muted), x + 5, 10, 300, 19)
                file.toolTip = name
                file.lineBreakMode = .byTruncatingMiddle
                help.stringValue = "⌘K  문헌을 골라 커서 위치에 삽입"
                return
            }
            if toolTab == 1 {
                add("tag", "라벨", 68, "라벨 생성 또는 변경") { self.labelDialog() }
                add("link", "상호 참조", 98, "기존 라벨의 번호나 페이지 삽입") { self.referenceMenu() }.tag = 405
                help.stringValue = "라벨을 지정한 뒤 상호 참조로 번호나 쪽을 삽입하세요."
                return
            }
        }
        func flowControl() {
            let button = contextTools.put(
                NSButton(checkboxWithTitle: "글자처럼 취급", target: self, action: #selector(toggleObjectFlow)), x + 2, 7,
                115, 24)
            button.state = paper.treatsAsText ? .on : .off
            button.toolTip = "본문을 따라 이동하고 남은 쪽부터 이어서 조판합니다. 이동 손잡이를 끌면 자유 배치로 바뀝니다."
            x += 120
        }
        if let box, block == nil, let spec = paper.boxSpec(box) {
            flowControl()
            add("arrow.up.and.down.and.arrow.left.and.right", "위치", 64, "쪽과 좌표로 배치") { self.boxPositionDialog() }
            add("square.dashed", "테두리", 86, "선 두께와 색상 변경") { self.showBoxBorders() }.tag = 406
            add("arrow.up.left.and.arrow.down.right", "크기", 72, "너비와 최소 높이 지정") { self.boxSizeDialog() }
            badge("\(Int(spec.width)) × \(Int(spec.height))", 79)
            divider()
            add("text.insert", "상자 해제", 90, "글자와 서식을 유지하고 상자만 제거") { self.paper.unwrapBox() }
            add("trash", "", 31, "글상자와 내용 삭제") { self.paper.deleteBox() }
            add("checkmark", "완료", 67, "글상자 뒤로 이동") {
                if let pair = self.paper.activeTextBox { self.paper.moveTo(pair.end.end) }
            }
            help.stringValue = "테두리로 이동  ·  모서리로 크기 변경"
            return
        }
        if let b = block, let index = paper.cellInput?.captionIndex {
            badge("캡션 편집", 61)
            let picker = NSPopUpButton()
            picker.addItem(withTitle: b.grid != nil ? "표 캡션" : "그림 전체 캡션")
            if b.photos.count > 1 || b.photos.first?.caption.isEmpty == false {
                for i in b.photos.indices { picker.addItem(withTitle: "(\(String(UnicodeScalar(97+i)!))) 개별 캡션") }
            }
            picker.selectItem(at: index + 1)
            picker.isEnabled = picker.numberOfItems > 1
            picker.target = self
            picker.action = #selector(switchCaption(_:))
            contextTools.put(picker, x, 5, 146, 28)
            x += 151
            divider()
            add("checkmark", "완료", 66, "캡션 적용  ⌘↩") { self.paper.finishCell() }.strong = true
            add("xmark", "취소", 62, "캡션 편집 취소  Esc") { self.paper.finishCell(false) }
            divider()
            add("slider.horizontal.3", "캡션 기본값", 110, "문서 전체 캡션의 기본 서식") { self.openCaptionFormat() }
            help.stringValue = "글자를 선택해 서식 변경   ·   ⌘↩ 완료    Esc 취소"
            return
        }
        if let b = block {
            let table = b.grid != nil
            let tablePart = b.photos.indices.contains(paper.photoIndex) && b.photos[paper.photoIndex].grid != nil
            help.stringValue =
                paper.cellInput != nil
                ? "Return 줄바꿈    Tab 다음 셀    ⌘↩ 완료    Esc 취소"
                : (table ? "손잡이로 이동  ·  셀을 두 번 클릭해 편집" : "드래그로 이동  ·  모서리로 크기 조절")
            add("chevron.left", table ? "표" : (b.grouped ? "그룹" : "그림"), table ? 55 : 67, "개체 선택 해제  Esc") {
                self.paper.finishCell()
                self.paper.moveTo(NSMaxRange(self.paper.selectedRange()))
            }.selected = true
            divider()
            if paper.cellInput == nil { groupTools(b) }
            if table {
                if paper.cellInput != nil {
                    add("checkmark", "완료", 66, "셀 편집 완료  ⌘↩") { self.paper.finishCell() }.strong = true
                } else {
                    add("pencil", "편집", 64, "셀을 두 번 클릭하거나 Return") { self.paper.startCell() }
                }
                fillButton = add("paintpalette", "셀 색", 73, "셀 전체 배경 채우기") { self.palette(true, cell: true) }
                fillButton?.swatch(b.grid?.decoration(paper.selectedSpan.r, paper.selectedSpan.c).fill ?? "")
                add("rectangle.compress.vertical", "병합", 64, "드래그한 셀 병합") {
                    self.paper.finishCell()
                    self.merge(false)
                }
                add("rectangle.expand.vertical", "분리", 64, "병합 해제") {
                    self.paper.finishCell()
                    self.merge(true)
                }
                add("plus", "", 32, "마지막 행 추가") {
                    self.paper.finishCell()
                    self.appendRow()
                }
            } else {
                if tablePart {
                    add("tablecells", "셀 편집", 77, "선택한 표의 셀 편집") { self.paper.startCell() }
                }
                add("arrow.up.left.and.arrow.down.right", "크기", 65, "그림 너비 변경") {
                    if self.paper.object?.position != nil && self.paper.object?.photos.count == 1 {
                        self.positionDialog()
                    } else {
                        self.sizeDialog()
                    }
                }
                if !tablePart { add("arrow.triangle.2.circlepath", "교체", 66, "선택한 이미지 교체") { self.replacePhoto() } }
            }
            divider()
            flowControl()
            add(
                "arrow.up.and.down.and.arrow.left.and.right", table ? "" : "위치", table ? 33 : 68, "페이지, X, Y, 너비 입력"
            ) {
                self.positionDialog()
            }
            if b.position != nil && !table {
                add("rectangle.dashed", "", 32, "원래 자리 유지 / 해제") {
                    self.paper.finishCell()
                    self.paper.changeBlock { $0.position?.reserve.toggle() }
                }.selected = b.position?.reserve == true
            }
            divider()
            add("captions.bubble", "캡션", 65, "캡션과 개별 설명") {
                self.paper.finishCell()
                self.captionDialog()
            }
            add("tag", table ? "" : "라벨", table ? 33 : 65, "참조 라벨 지정") {
                self.paper.finishCell()
                self.labelDialog()
            }
            divider()
            add("trash", "", 31, "선택 항목 삭제") {
                self.paper.finishCell()
                self.deleteBlock()
            }
        } else {
            help.stringValue = "수식  $…$  ·  $$…$$      두 번 클릭해 원문 편집"
            add("tablecells", "표", 56, "고정 열 너비 표 삽입") { self.newTable() }
            add("photo", "그림", 70, "그림 파일 삽입") { self.importPictures(group: false) }
            add("textbox", "글상자", 83, "테두리와 크기를 바꿀 수 있는 글상자 삽입") { self.insertTextBox() }
        }
    }
    func fields(_ title: String, _ message: String, _ items: [(String, String)], button: String = "적용") -> [String]?
    {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let view = Panel(.clear)
        view.frame = NSRect(x: 0, y: 0, width: 368, height: CGFloat(items.count * 36))
        var inputs = [NSTextField]()
        for (i, pair) in items.enumerated() {
            let y = CGFloat(i) * 36
            view.put(label(pair.0, 12, .medium), 0, y + 4, 92, 18)
            let field = view.put(NSTextField(string: pair.1), 92, y, 275, 25)
            field.placeholderString = pair.0
            inputs.last?.nextKeyView = field
            inputs.append(field)
        }
        alert.accessoryView = view
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "취소")
        alert.window.initialFirstResponder = inputs.first
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return inputs.map { $0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    func insertNew(_ block: Block) {
        paper.finishCell()
        window.makeFirstResponder(paper)
        if paper.object != nil { paper.moveTo(NSMaxRange(paper.selectedRange())) }
        paper.photoIndex = 0
        paper.selectedSpan = Span(0, 0)
        if paper.insertEditableText(block.string, replacing:paper.selectedRange(), block:block) { return }
        paper.replaceBlock(block)
    }
    @objc func insertPicture() { importPictures(group: false) }
    @objc func newTable() {
        guard
            let a = fields(
                "표 삽입", "행은 1~\(Grid.rowLimit)개, 열은 1~10개까지 만들 수 있습니다.\n셀을 두 번 클릭해 입력하고 열 경계를 끌어 조절하세요.",
                [("행", "3"), ("열", "3")], button: "삽입")
        else { return }
        guard let r = Int(a[0]), let c = Int(a[1]), (1...Grid.rowLimit).contains(r), (1...10).contains(c) else {
            showError(Problem("행과 열 개수를 확인하세요."))
            return
        }
        insertNew(Block(grid: Grid(rows: r, cols: c), inlineWidth: r > 24 ? 10000 : nil))
    }
    func appendRow() {
        guard var g = paper.object?.grid, g.values.count < Grid.rowLimit else {
            NSSound.beep()
            return
        }
        g.values.append(Array(repeating: "", count: g.widths.count))
        paper.changeBlock {
            $0.grid = g
            if g.values.count > 24 && !$0.inText && $0.position == nil { $0.inlineWidth = 10000 }
        }
        paper.selectedSpan = Span(g.values.count - 1, 0)
    }
    func merge(_ split: Bool) {
        let span = paper.selectedSpan
        guard let g = paper.object?.grid else { return }
        if !split && span.single {
            showError(Problem("먼저 합칠 셀들을 마우스로 드래그해 선택하세요."))
            return
        }
        if split && !g.merges.contains(where: { $0.overlaps(span) }) {
            NSSound.beep()
            return
        }
        paper.changeBlock { $0.grid?.merge(span, split: split) }
        if split { paper.selectedSpan = Span(span.r, span.c) }
    }
    func deleteBlock() {
        guard paper.object != nil else { return }
        paper.insertText("", replacementRange: paper.selectedRange())
    }
    func choosePhotos(_ multiple: Bool) -> [Photo]? {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .gif, .bmp]
        p.allowsMultipleSelection = multiple
        p.message = multiple ? "한 장 또는 나란히 놓을 그림을 최대 여섯 장 선택하세요." : "교체할 그림을 선택하세요."
        guard p.runModal() == .OK else { return nil }
        do {
            guard p.urls.count <= 6 else { throw Problem("그림은 한 그룹에 최대 여섯 장까지 넣을 수 있습니다.") }
            return try p.urls.map(Photo.read)
        } catch {
            showError(error)
            return nil
        }
    }
    func importPictures(group: Bool) {
        let selected = group && paper.object?.grid == nil && paper.object != nil
        guard let photos = choosePhotos(true), !photos.isEmpty else { return }
        if selected {
            guard let b = paper.object, photos.count + b.photos.count <= 6 else {
                showError(Problem("그림은 한 그룹에 최대 여섯 장까지 넣을 수 있습니다."))
                return
            }
            paper.changeBlock {
                $0.photos += photos
                $0.distribute()
            }
        } else {
            var b = Block(photos: photos)
            b.distribute()
            insertNew(b)
        }
    }
    func replacePhoto() {
        guard let p = choosePhotos(false)?.first else { return }
        let i = paper.photoIndex
        paper.changeBlock { b in
            b.photos[i].png = p.png
            b.photos[i].id = p.id
        }
    }
    func deletePhoto() {
        guard let b = paper.object else { return }
        let i = paper.photoIndex
        if b.photos.count == 1 {
            deleteBlock()
            return
        }
        paper.photoIndex = 0
        paper.changeBlock {
            $0.photos.remove(at: i)
            $0.collapseLastPart()
        }
    }
    func sizeDialog() {
        let k = paper.photoIndex
        guard let b = paper.object, b.photos.indices.contains(k) else { return }
        if b.inText && b.photos.count == 1, let width = b.inlineWidth {
            guard
                let answer = fields("그림 크기", "가로세로 비율을 유지하며, 페이지를 넘으면 나눠 표시합니다.", [("너비 (pt)", String(Int(width)))])
            else { return }
            guard let pt = Double(answer[0]), (20...2000).contains(pt) else {
                showError(Problem("너비는 20~2000 pt로 입력하세요."))
                return
            }
            paper.changeBlock { $0.inlineWidth = pt }
            return
        }
        let percent = Int(round(100 * b.photos[k].width))
        guard let a = fields("그림 크기", "본문 폭 대비 너비를 입력하세요. 가로세로 비율은 유지됩니다.", [("너비 (%)", String(percent))]) else {
            return
        }
        guard let d = Double(a[0]), (8...100).contains(d) else {
            showError(Problem("8~100 사이의 숫자를 입력하세요."))
            return
        }
        paper.changeBlock { $0.resize(k, d / 100) }
    }
    func captionDialog() { paper.startCaption(-1) }
    @objc func switchCaption(_ picker: NSPopUpButton) {
        let target = picker.indexOfSelectedItem - 1
        paper.startCaption(target)
    }
    @objc func labelDialog() {
        paper.finishCell()
        let r = paper.selectedRange()
        let b = paper.object
        let target = paper.tokens.first { t in
            (t.math == 2
                || (t.latex?.display == true
                    && (Syntax.headings.contains(t.latex!.name)
                        || ["equation", "align", "gather", "theorem", "lemma", "definition"].contains(t.latex!.name))))
                && (r.location == t.start || r.location == t.end)
        }
        let existing = b?.label ?? target.flatMap { Syntax.labels($0.text).first } ?? ""
        let prefix = b != nil ? (b?.grid == nil ? "fig" : "tab") : (target?.math == 2 ? "eq" : "sec")
        let labels = current.labels
        var n = 1
        while labels.contains("\(prefix):\(n)") { n += 1 }
        let title = b != nil ? (b?.grid == nil ? "그림" : "표") : (target == nil ? "본문 위치" : "선택한 수식 또는 제목")
        guard
            let a = fields(
                "\(title) 라벨", "영문, 숫자, 콜론, 마침표, 밑줄, 하이픈을 사용하세요.\n참조 버튼으로 이 라벨을 불러올 수 있습니다.",
                [("라벨", existing.isEmpty ? "\(prefix):\(n)" : existing)])
        else { return }
        let name = a[0]
        guard validLabel(name), name == existing || !labels.contains(name) else {
            showError(Problem("라벨 이름이 중복되었거나 형식이 올바르지 않습니다."))
            return
        }
        let command = "\\label{\(name)}"
        if !existing.isEmpty && name != existing && labels.filter({ $0 == existing }).count == 1 {
            renameLabel(existing, to: name)
            window.makeFirstResponder(paper)
            return
        }
        if b != nil {
            paper.changeBlock { $0.label = name }
        } else if let t = target {
            var value = t.text
            if !existing.isEmpty {
                value = value.replacingOccurrences(of: "\\label{\(existing)}", with: command)
            } else if t.math == 2 {
                value = "\\begin{equation}" + t.expression + command + "\\end{equation}"
            } else if let end = value.range(of: "\\end{", options: .backwards) {
                value.insert(contentsOf: command, at: end.lowerBound)
            } else {
                value += command
            }
            paper.insertText(value, replacementRange: t.range)
        } else {
            paper.insertText(command, replacementRange: NSRange(location: NSMaxRange(r), length: 0))
        }
        window.makeFirstResponder(paper)
    }
    func renameLabel(_ old: String, to name: String) {
        guard let store = paper.textStorage, validLabel(old), validLabel(name) else { return }
        // Apply the definition and all exact matching references as one undoable edit.
        let replacement = NSMutableAttributedString(attributedString: store)
        var mapped = paper.selectedRange()
        for t in paper.tokens.reversed() {
            if var b = t.block, b.labels.contains(old) {
                if b.label == old { b.label = name }
                b.aliases = b.aliases?.map { $0 == old ? name : $0 }
                for i in b.photos.indices {
                    b.photos[i].aliases = b.photos[i].aliases?.map { $0 == old ? name : $0 }
                }
                for i in b.photos.indices where b.photos[i].label == old { b.photos[i].label = name }
                replacement.replaceCharacters(in: t.range, with: b.string)
            } else if t.isSource {
                let pattern =
                    #"\\(?:label|ref|pageref|eqref)\{("# + NSRegularExpression.escapedPattern(for: old) + #")\}"#
                let re = try! NSRegularExpression(pattern: pattern)
                for match in re.matches(in: t.text, range: NSRange(location: 0, length: t.length)).reversed() {
                    var r = match.range(at: 1)
                    r.location += t.start
                    if NSMaxRange(r) <= mapped.location {
                        mapped.location += name.utf16.count - r.length
                    } else if r.location < NSMaxRange(mapped) {
                        mapped.length = max(0, mapped.length + name.utf16.count - r.length)
                    }
                    replacement.replaceCharacters(in: r, with: name)
                }
            }
        }
        let all = NSRange(location: 0, length: store.length)
        paper.breakUndoCoalescing()
        guard paper.shouldChangeText(in: all, replacementString: replacement.string) else { return }
        store.setAttributedString(replacement)
        if NSMaxRange(mapped) <= store.length { paper.setSelectedRange(mapped) }
        paper.didChangeText()
    }
    @objc func referenceMenu() {
        paper.finishCell()
        let names = current.labels
        guard !names.isEmpty else {
            showError(Problem("등록된 라벨이 없습니다. 라벨 버튼으로 먼저 추가하세요."))
            return
        }
        let m = NSMenu()
        for (title, cmd) in [("번호 참조", "ref"), ("페이지 참조", "pageref"), ("수식 번호 · 괄호 포함", "eqref")] {
            let header = m.addItem(withTitle: title, action: nil, keyEquivalent: "")
            header.isEnabled = false
            for name in names {
                let item = m.addItem(withTitle: name, action: #selector(reference(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = "\\\(cmd){\(name)}"
            }
            m.addItem(.separator())
        }
        m.popUp(positioning: nil, at: .zero, in: contextTools.viewWithTag(405) ?? contextTools)
    }
    @objc func reference(_ item: NSMenuItem) {
        guard let code = item.representedObject as? String else { return }
        paper.finishCell()
        window.makeFirstResponder(paper)
        if paper.object != nil { paper.moveTo(NSMaxRange(paper.selectedRange())) }
        paper.insertText(code, replacementRange: paper.selectedRange())
    }
}
