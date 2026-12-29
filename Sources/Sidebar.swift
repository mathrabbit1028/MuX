import AppKit

private final class PreambleTextView: NSTextView {
    private let manager = UndoManager()
    override var undoManager: UndoManager? { manager }
}
extension Editor {
    func makeSide(reset: Bool = false) {
        let top = reset ? 0 : sidebar.contentView.bounds.minY
        content.subviews.forEach { $0.removeFromSuperview() }
        preEditor = nil
        formatSummaries.removeAll()
        var y: CGFloat = 7
        @discardableResult func text(
            _ s: String, _ size: CGFloat = 12, _ color: NSColor = dark, _ weight: NSFont.Weight = .regular
        ) -> NSTextField {
            let t = content.put(label(s, size, weight, color), 18, y, 230, 20)
            t.toolTip = s
            y += size >= 13 ? 26 : 21
            return t
        }
        func line() {
            y += 9
            content.put(Panel(edge), 18, y, 230, 1)
            y += 16
        }
        func action(_ symbol: String, _ name: String, _ hint: String, _ fn: @escaping () -> Void) {
            let button = content.put(Tool(symbol, hint, name, action: fn), 18, y, 230, 31)
            button.layer?.borderWidth = 0.75
            button.layer?.borderColor = edge.cgColor
            y += 37
        }
        let profile = settings.classProfile
        if let p = try? profile.parsed() { paper.captionDefaults = PageFormat(p) }
        text("문서 클래스", 13, dark, .semibold)
        let card = content.put(Panel(.clear), 18, y, 230, 60)
        let mark = card.put(NSImageView(), 1, 17, 25, 25)
        mark.image = symbol("doc.text", "문서 클래스", 20)
        mark.contentTintColor = accentInk
        let name = profile.title ?? settings.cls
        card.put(label(name, 14, .medium, dark), 35, 8, 190, 21).toolTip = name
        let desc =
            settings.cls + ".cls"
            + (profile.resources[settings.cls + ".cls"] == nil ? "  ·  MacTeX" : "  ·  문서 내장")
        card.put(label(desc, 11.5, .regular, muted), 35, 31, 190, 18).toolTip = desc
        y += 69
        let file = settings.cls + ".cls"
        let opts = settings.options[file] ?? ""
        action("slider.horizontal.3", opts.isEmpty ? "클래스 옵션" : opts, "클래스 옵션 · " + opts) { self.options(file) }
        line()
        text("페이지와 문단", 13, dark, .semibold)
        for (i, title) in ["용지와 여백", "단과 문단", "캡션 기본값"].enumerated() {
            let row = content.put(
                Tool("", title + " 설정") { [weak self] in self?.editPageFormat(i) }, 12, y, 241, 48)
            let icon = row.put(NSImageView(), 7, 15, 19, 19)
            icon.image = symbol(["doc", "text.alignleft", "captions.bubble"][i], title, 15)
            icon.contentTintColor = accentInk
            row.put(label(title, 12.5, .medium), 35, 6, 182, 18)
            let desc = row.put(label("", 11.5, .regular, muted), 35, 26, 199, 18)
            formatSummaries.append(desc)
            let arrow = row.put(NSImageView(), 219, 17, 13, 13)
            arrow.image = symbol("chevron.right", title, 11)
            arrow.contentTintColor = muted
            y += 49
        }
        refreshFormatSummary()
        line()
        text("스타일 및 패키지", 13, dark, .semibold)
        let rows = settings.packages
        if rows.isEmpty { text("추가한 스타일이 없습니다.", 12, muted) }
        for name in rows {
            let key = name + ".sty"
            let local = profile.resources[key] != nil
            let t = content.put(label(name, 13, .medium, local ? accentInk : dark), 19, y, 157, 18)
            t.font = .monospacedSystemFont(ofSize: 12.5, weight: .medium)
            t.toolTip = key
            let options = settings.options[key] ?? ""
            let desc =
                options.isEmpty
                ? (local ? "내장 스타일" : (builtins.first { $0.file == key }?.desc ?? "MacTeX 패키지")) : options
            content.put(label(desc, 11.5, .regular, muted), 19, y + 19, 164, 17).toolTip = desc
            content.put(Tool("ellipsis", key + " 옵션") { self.options(key) }, 183, y + 2, 30, 29)
            content.put(Tool("minus.circle", "이 문서에서 제거") { self.removePackage(key) }, 216, y + 2, 30, 29)
            y += 46
        }
        let nested = profile.dependencies.filter { $0.hasSuffix(".sty") && !settings.files.contains($0) }
        for key in nested {
            text("↳ " + key, 12, accentInk, .medium).toolTip = "클래스 또는 다른 스타일이 불러온 파일"
        }
        y += 5
        action("books.vertical", "스타일 라이브러리", "개인 .sty 라이브러리에서 추가") { self.chooseStyleFile() }
        action("magnifyingglass", "패키지 검색", "MacTeX에서 설치된 패키지 찾기") { self.searchPackage() }
        text("자동 지원   amsmath · xcolor", 11.5, muted)
        line()
        text("내 라이브러리", 13, dark, .semibold)
        action("square.and.arrow.down", "현재 클래스 저장", "패키지와 Preamble을 포함해 저장") { self.saveCurrentClass() }
        action("folder", "라이브러리 관리", "사용자 클래스와 스타일 등록 또는 삭제") { self.manageLibrary() }
        if !profile.dependencies.isEmpty {
            line()
            text("문서에 내장된 파일", 13, dark, .semibold)
            if profile.resources.isEmpty { text("내장한 사용자 파일이 없습니다.", 12, muted) }
            for name in profile.dependencies {
                if ProjectFiles.isFont(name) {
                    text(name, 11, muted)
                    continue
                }
                let b = content.put(Tool("doc.text", name, name) { self.viewResource(name) }, 18, y, 230, 29)
                b.toolTip = name
                y += 30
            }
        }
        content.frame = NSRect(x: 0, y: 0, width: 251, height: y + 22)
        sidebar.contentView.scroll(to: NSPoint(x: 0, y: min(top, max(0, y + 22 - sidebar.contentSize.height))))
    }
    func codeEditor(_ source: String, width: CGFloat, height: CGFloat) -> (NSScrollView, NSTextView) {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        let editor = PreambleTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.allowsUndo = true
        editor.usesFindBar = true
        editor.textContainerInset = NSSize(width: 5, height: 9)
        editor.font = .monospacedSystemFont(ofSize: width > 300 ? 13 : 11.5, weight: .regular)
        editor.textColor = dark
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.containerSize = NSSize(
            width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.string = source
        scroll.documentView = editor
        return (scroll, editor)
    }
    @objc func expandEditor() {
        paper.bandEditor?.finish(true)
        paper.finishCell()
        let source = settings.classProfile.source
        let a = NSAlert()
        a.messageText = "Preamble 수정"
        a.informativeText = "패키지, 클래스 옵션, 사용자 명령을 편집할 수 있습니다. 클래스 교체는 파일 메뉴에서 진행하세요."
        let bounds = window.screen?.visibleFrame.size ?? CGSize(width: 1100, height: 730)
        let (scroll, editor) = codeEditor(
            source, width: min(760, bounds.width - 210), height: min(540, bounds.height - 260))
        a.accessoryView = scroll
        a.addButton(withTitle: "변경 적용")
        a.addButton(withTitle: "취소")
        a.window.initialFirstResponder = editor
        editor.identifier = NSUserInterfaceItemIdentifier("PreambleSource")
        preEditor = editor
        defer {
            preEditor = nil
            window.makeFirstResponder(paper)
        }
        while a.runModal() == .alertFirstButtonReturn {
            if applyDraft() { break }
        }
    }
    func viewResource(_ file: String) {
        guard settleDraft() else { return }
        guard let data = settings.profile?.resources[file] else { return }
        let a = NSAlert()
        a.messageText = file
        a.informativeText = "이 문서에 포함된 파일입니다. 수정 사항은 현재 문서에만 적용됩니다."
        let source = String(data: data, encoding: .utf8)
        let (scroll, editor) = codeEditor(
            source ?? String(decoding: data, as: UTF8.self), width: 600,
            height: min(420, (window.screen?.visibleFrame.height ?? 710) - 255))
        editor.isEditable = source != nil
        a.accessoryView = scroll
        a.addButton(withTitle: source == nil ? "닫기" : "변경 적용")
        a.addButton(withTitle: "취소")
        while a.runModal() == .alertFirstButtonReturn, source != nil, editor.string != source {
            var next = settings.classProfile
            next.resources[file] = Data(editor.string.utf8)
            if applyProfile(next) { return }
        }
    }
    func options(_ file: String) {
        let desc = library.all.first(where: { $0.file == file })?.desc ?? "현재 문서에 적용한 설정을 편집합니다."
        if let value = fields(file, desc + "\n옵션을 쉼표로 구분해 입력하세요.", [("옵션", settings.options[file] ?? "")])?.first {
            editPackage(file, options: value)
        }
    }
    func removePackage(_ file: String) {
        let a = NSAlert()
        a.messageText = "‘\(file)’을 문서에서 제거할까요?"
        a.informativeText = "Preamble에서 이 패키지 선언을 제거합니다. 개인 라이브러리에 저장한 파일은 유지됩니다."
        a.addButton(withTitle: "제거")
        a.addButton(withTitle: "취소")
        if a.runModal() == .alertFirstButtonReturn { editPackage(file, options: nil) }
    }
    func editPackage(_ file: String, options: String?, files: [String: Data] = [:]) {
        do {
            var next = settings.classProfile
            next.source = try next.parsed().setting(file, options: options).text
            _ = applyProfile(next, supplement: files)
        } catch { showError(error) }
    }
}

extension Editor {
    func refreshFormatSummary() {
        guard formatSummaries.count == 3, let parsed = try? settings.classProfile.parsed() else { return }
        let d = PageFormat(parsed, metrics: formatMetrics)
        let margins = d.margins.map { pageNumber($0) }
        let size = PageFormat.capSizeNames[PageFormat.capSizes.firstIndex(of: d.captionSize) ?? 0]
        let caption = [
            ["rm": "세리프", "sf": "산세리프", "tt": "고정폭"][d.captionFace] ?? "", size, d.captionBold ? "굵게" : "",
            d.captionItalic ? "기울임" : "",
            ["": "", "centering": "가운데", "raggedright": "왼쪽", "raggedleft": "오른쪽", "justified": "양쪽"][
                d.captionAlign] ?? "",
        ].filter { !$0.isEmpty }.joined(separator: " · ")
        let margin = Set(margins).count == 1 ? " · \(margins[0]) mm" : " · 개별 여백"
        let rows = [
            "\(d.paperName) \(d.landscape ? "가로":"세로")" + margin,
            "\(d.columns)단 · 줄간격 \(pageNumber(d.spread))배 · 첫 줄 \(pageNumber(d.indent)) pt", caption,
        ]
        for (f, value) in zip(formatSummaries, rows) {
            f.stringValue = value
            f.toolTip = value
        }
    }
    @objc func openPageFormat() { editPageFormat(0) }
    @objc func openCaptionFormat() { editPageFormat(2) }
    func editPageFormat(_ tab: Int) {
        guard settleDraft() else { return }
        paper.finishCell()
        do {
            let profile = settings.classProfile
            let p = try profile.parsed()
            let old = PageFormat(p, metrics: formatMetrics)
            let dialog = FormatPanel(old, tab: tab)
            while dialog.alert.runModal() == .alertFirstButtonReturn {
                var next = profile
                next.source = try LayoutCode.update(p, from: old, to: dialog.value()).text
                if next.source == profile.source || applyProfile(next) { return }
            }
        } catch { showError(error) }
    }
}
