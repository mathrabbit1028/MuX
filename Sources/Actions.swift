import AppKit
import UniformTypeIdentifiers

extension Editor {
    func installMenu(welcome: Bool = false) {
        let main = NSMenu()
        func group(_ title: String) -> NSMenu {
            let i = main.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let m = NSMenu(title: title)
            i.submenu = m
            return m
        }
        func add(_ m: NSMenu, _ name: String, _ key: String, _ action: Selector, _ owner: AnyObject? = nil)
            -> NSMenuItem
        {
            let i = m.addItem(withTitle: name, action: action, keyEquivalent: key)
            i.target = owner
            return i
        }
        let app = group("MuX")
        _ = add(app, "MuX 정보", "", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), NSApp)
        _ = add(app, "MuX 가리기", "h", #selector(NSApplication.hide(_:)), NSApp)
        _ = add(app, "MuX 종료", "q", #selector(NSApplication.terminate(_:)), NSApp)
        let file = group("파일")
        _ = add(file, "새 문서", "n", #selector(newFile), self)
        _ = add(file, "새 탭", "t", #selector(newFile), self)
        _ = add(file, "열기…", "o", #selector(openFile), self)
        _ = add(file, "LaTeX 파일 가져오기…", "O", #selector(chooseTeX), self)
        file.addItem(.separator())
        if welcome {
            _ = add(file, "창 닫기", "W", #selector(NSWindow.performClose(_:)))
            NSApp.mainMenu = main
            return
        }
        _ = add(file, "문서 클래스 변경…", "", #selector(changeClass), self)
        _ = add(file, "현재 클래스를 라이브러리에 저장…", "", #selector(saveCurrentClass), self)
        _ = add(file, "라이브러리 관리…", "", #selector(manageLibrary), self)
        file.addItem(.separator())
        _ = add(file, "환경과 표 예제 열기", "", #selector(openFlowDemo), self)
        _ = add(file, "쪽 나눔과 간격 예제 열기", "", #selector(openCommandDemo), self)
        _ = add(file, "표와 그림 예제 열기", "", #selector(objectExample), self)
        _ = add(file, "예제 문서 열기", "", #selector(example), self)
        _ = add(file, "저장", "s", #selector(saveFile), self)
        _ = add(file, "다른 이름으로 저장…", "S", #selector(saveAs), self)
        file.addItem(.separator())
        _ = add(file, "PDF 내보내기…", "e", #selector(pdf), self)
        _ = add(file, "XeLaTeX 소스 내보내기…", "E", #selector(tex), self)
        _ = add(file, "탭 닫기", "w", #selector(closeCurrentTab), self)
        _ = add(file, "창 닫기", "W", #selector(NSWindow.performClose(_:)))
        let edit = group("편집")
        _ = add(edit, "실행 취소", "z", Selector(("undo:")))
        _ = add(edit, "다시 실행", "Z", Selector(("redo:")))
        edit.addItem(.separator())
        _ = add(edit, "오려두기", "x", #selector(NSText.cut(_:)))
        _ = add(edit, "복사", "c", #selector(NSText.copy(_:)))
        _ = add(edit, "붙여넣기", "v", #selector(NSText.paste(_:)))
        _ = add(edit, "전체 선택", "a", #selector(NSText.selectAll(_:)))
        edit.addItem(.separator())
        _ = add(edit, "찾기…", "f", #selector(beginSearch), self)
        let commands = group("명령")
        _ = add(commands, "문서 에이전트…", "j", #selector(openAgent), self)
        commands.addItem(.separator())
        let newPage = add(commands, "쪽 나눔", "\r", #selector(insertPageBreak), self)
        newPage.keyEquivalentModifierMask = [.command, .shift]
        commands.addItem(.separator())
        add(commands, "여백에 조판 명령 표시", "", #selector(toggleCommands(_:)), self).state = .on
        let format = group("서식")
        _ = add(format, "용지와 문단 설정…", "", #selector(openPageFormat), self)
        _ = add(format, "캡션 기본값…", "", #selector(openCaptionFormat), self)
        format.addItem(.separator())
        let dots = add(format, "글머리 기호", "8", #selector(bullets), self)
        dots.keyEquivalentModifierMask = [.command, .shift]
        let nums = add(format, "번호 매기기", "7", #selector(numbers), self)
        nums.keyEquivalentModifierMask = [.command, .shift]
        format.addItem(.separator())
        for (i, k) in ["b", "i", "u", ""].enumerated() {
            add(format, ["굵게", "기울임", "밑줄", "취소선"][i], k, #selector(chooseStyle(_:)), self).tag = i
        }
        let code = add(format, "고정폭 글꼴 (\\texttt)", "m", #selector(chooseStyle(_:)), self)
        code.keyEquivalentModifierMask = [.command,.shift]
        code.tag = 4
        _ = add(format, "Preamble 수정…", "", #selector(expandEditor), self)
        _ = add(format, "문서 설정", "1", #selector(toggleSide), self)
        _ = add(format, "클래스 또는 패키지 등록…", "", #selector(importResource), self)
        let view = group("보기")
        _ = add(view, "이전 탭", "{", #selector(previousTab), self)
        _ = add(view, "다음 탭", "}", #selector(nextTab), self)
        view.addItem(.separator())
        _ = add(view, "확대", "=", #selector(bigger), self)
        _ = add(view, "축소", "-", #selector(smaller), self)
        _ = add(view, "실제 크기", "0", #selector(actual), self)
        _ = add(view, "조판 정보", "", #selector(report), self)
        let force = add(view, "다시 조판", "\r", #selector(rebuild), self)
        force.keyEquivalentModifierMask = [.command]
        let insert = group("삽입")
        _ = add(insert, "표…", "", #selector(newTable), self)
        _ = add(insert, "그림…", "", #selector(insertPicture), self)
        _ = add(insert, "글상자", "", #selector(insertTextBox), self)
        let references = group("참조")
        _ = add(references, "라벨…", "", #selector(labelDialog), self)
        _ = add(references, "상호 참조", "", #selector(referenceMenu), self)
        let citations = group("인용")
        _ = add(citations, "인용…", "k", #selector(cite), self)
        _ = add(citations, "인용 자료 수정…", "", #selector(editBibliography), self)
        NSApp.mainMenu = main
    }
    @objc func bigger() { setZoom(paper.zoom + 0.1) }
    @objc func smaller() { setZoom(paper.zoom - 0.1) }
    @objc func actual() { setZoom(1) }
    var exampleTitle: String {
        if initial.string.contains("두 쪽에 걸친 인용문") { return "환경과 표" }
        if initial.runs.contains(where: { $0.block != nil }) { return "소리의 모양" }
        if initial.string.contains("\\newpage") { return "쪽 나눔과 간격" }
        return "파동의 언어"
    }
    func updateName() {
        let name =
            currentURL?.deletingPathExtension().lastPathComponent ?? settings.imported?.title
            ?? (isExample ? exampleTitle : activeTab.untitled)
        let url = currentURL ?? importURL
        let filename = url?.lastPathComponent ?? name
        activeTab.filename = filename
        title.stringValue = filename + (updated ? "  ·" : "")
        title.toolTip = updated ? filename + " · 저장하지 않은 변경 사항" : filename
        pathLabel.stringValue = url?.deletingLastPathComponent().path ?? ""
        pathLabel.toolTip = url?.path
        arrangeTitle()
        window.title = "\(name) — MuX"
        window.isDocumentEdited = documents.contains { $0.updated }
    }
    func load(_ source: MuXDocument, url: URL?, example: Bool = false) {
        let f = source.recoverTextFrames().editableCopy().explicitLists().upgradeRawObjects()
        paper.finishCell(false)
        compileCache = CompileCache()
        activeDocumentKey = []
        currentURL = url
        initial = f
        settings = f.settings
        if settings.profile == nil, let resolved = try? library.prepared(settings.classProfile) {
            try? settings.install(resolved)
        }
        preEditor = nil
        paper.normal = .body
        importURL = nil
        toolTab = 0
        isExample = example
        paper.editingMath = nil
        paper.selectedSpan = Span(0, 0)
        paper.photoIndex = 0
        paper.dragAction = nil
        paper.dragPreview = nil
        paper.boxResize = nil
        paper.boxMove = nil
        paper.picks = []
        paper.picking = false
        paper.selectionDrag = nil
        paper.layoutPDF = nil
        formatMetrics = nil
        paper.waitingForCaret = false
        paper.textStorage?.setAttributedString(f.attributed)
        paper.setSelectedRange(NSRange(location: 0, length: 0))
        paper.typingAttributes = (f.runs.first?.style ?? Style.body).attrs
        initial = current
        paper.undoManager?.removeAllActions()
        paper.reframe()
        scroll.contentView.scroll(to: NSPoint(x: max(0, (paper.frame.width - scroll.contentSize.width) / 2), y: 0))
        makeSide(reset: true)
        schedule()
        paper.moveTo(0)
        window.makeFirstResponder(paper)
    }
    func schedule(force: Bool = false) {
        compileTicket?.cancel()
        revision += 1
        let version = revision
        pending?.cancel()
        let doc = current
        if fontProfile != settings.classProfile {
            fontProfile = settings.classProfile
            inheritsHangul = settings.hasHangulFont
        }
        updated = doc != initial || (currentURL == nil && settings.imported != nil)
        updateName()
        pageCount()
        syncTools()
        if settings.files != activeDocumentKey {
            paper.custom = declarations()
            activeDocumentKey = settings.files
        }
        let tokens = doc.tokens(editing: paper.editingMath, custom: paper.custom)
        paper.twoColumns =
            paper.layoutPDF?.metrics.map { $0.columns == 2 }
            ?? ((settings.cls == "IEEEtran"
                && !(settings.options[settings.cls + ".cls"] ?? "").contains("onecolumn"))
                || (settings.options[settings.cls + ".cls"] ?? "").contains("twocolumn"))
        paper.provisional(tokens)
        syncTools()
        ready = false
        status.textColor = muted
        status.stringValue = paper.editingMath == nil ? "조판 중…" : "원문 편집 중  ·  Return으로 완료"
        message = ""
        if paper.hasMarkedText() {
            status.stringValue = "입력 중…"
            return
        }
        if manual && !force && paper.layoutPDF != nil {
            status.stringValue = "수동 조판  ·  ⌘↩"
            return
        }
        let engine = TeX(settings: settings, tokens: tokens, library: library)
        let ticket = CompileTicket()
        let cache = compileCache
        compileTicket = ticket
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.revision == version else { return }
            self.queue.async {
                guard DispatchQueue.main.sync(execute: { self.revision == version }) else { return }
                let outcome = Result { try engine.render(cache: cache, ticket: ticket) }
                DispatchQueue.main.async {
                    guard self.revision == version else { return }
                    switch outcome {
                    case .success(let layout):
                        let firstLayout = self.paper.layoutPDF == nil && !self.paper.waitingForCaret
                        self.paper.commit(layout)
                        if self.formatMetrics != layout.metrics {
                            self.formatMetrics = layout.metrics
                            self.refreshFormatSummary()
                        }
                        self.syncObjects()
                        if firstLayout {
                            self.scroll.contentView.scroll(
                                to: NSPoint(
                                    x: max(0, (self.paper.frame.width - self.scroll.contentSize.width) / 2), y: 0))
                        }
                        self.message = layout.warnings
                        self.ready = self.paper.editingMath == nil
                        if self.ready {
                            self.status.stringValue = layout.warnings.isEmpty ? "✓  PDF 조판 완료" : "⚠  조판 경고 보기"
                            self.status.textColor = layout.warnings.isEmpty ? accentInk : ink("AA5B1C")
                        }
                    case .failure(let error):
                        self.status.stringValue = "⚠  조판 오류 보기"
                        self.status.textColor = ink("B43926")
                        self.message = error.localizedDescription
                    }
                    self.pageCount()
                }
            }
        }
        pending = task
        DispatchQueue.main.asyncAfter(
            deadline: .now() + (force || paper.layoutPDF == nil || paper.object != nil ? 0.01 : 0.115),
            execute: task)
    }
    @objc func rebuild() {
        if paper.cellInput != nil {
            paper.finishCell()
            if !manual { return }
        }
        schedule(force: true)
    }
    @objc func report() {
        let alert = NSAlert()
        alert.messageText = status.stringValue
        alert.informativeText =
            message.isEmpty
            ? "XeLaTeX  ·  \(settings.files.joined(separator:", "))\n\n완료된 화면과 내보내는 PDF는 같은 파일입니다. 조판 중에는 변경된 줄을 임시로 표시합니다."
            : String(message.prefix(1250))
        alert.addButton(withTitle: "확인")
        alert.addButton(withTitle: "다시 조판")
        if alert.runModal() == .alertSecondButtonReturn { rebuild() }
    }
    func showError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "MuX"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
    func allowDiscard() -> Bool {
        if !settleDraft() { return false }
        paper.finishCell()
        if !updated { return true }
        let alert = NSAlert()
        alert.messageText = "‘\(activeTab.filename)’의 변경사항을 저장할까요?"
        alert.informativeText = "저장하지 않으면 변경사항이 사라집니다."
        alert.addButton(withTitle: "저장")
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "저장 안 함")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save(to: currentURL)
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
    @objc func newFile() { addDocument(MuXDocument(), url:nil, reuseBlank:false) }
    @objc func example() { addDocument(.sample, url:nil, example:true) }
    @objc func openFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [UTType(exportedAs:"app.mux.document"), texType]
        p.allowsMultipleSelection = true
        if p.runModal() == .OK { enqueueOpen(p.urls) }
    }
    func application(_ app: NSApplication, open urls: [URL]) {
        DispatchQueue.main.async { self.enqueueOpen(urls) }
    }
    func openURL(_ url: URL) {
        guard url.isFileURL else { return }
        if let existing = document(at:url) { activateTab(existing); return }
        if url.pathExtension.lowercased() == "tex" { enqueueOpen([url]); return }
        guard url.pathExtension.lowercased() == "mux" else { return }
        do {
            var f = try JSONDecoder().decode(MuXDocument.self, from: Data(contentsOf: url))
            if let profile = f.settings.profile { try f.settings.install(profile) }
            guard
                f.runs.allSatisfy({
                    $0.style.valid && ($0.block.map { $0.valid } ?? true) && ($0.block == nil || $0.text == marker)
                })
            else { throw Problem("올바른 MuX 문서가 아닙니다.") }
            let alert = NSAlert()
            alert.messageText = "이 문서를 XeLaTeX로 조판할까요?"
            alert.informativeText = "문서에 TeX 명령이 포함될 수 있습니다. 신뢰하는 문서만 열어 주세요."
            alert.addButton(withTitle: "열기")
            alert.addButton(withTitle: "취소")
            if alert.runModal() == .alertFirstButtonReturn { addDocument(f, url: url) }
        } catch { showError(error) }
    }
    func destination(_ ext: String) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [ext == "mux" ? UTType(exportedAs:"app.mux.document") : (UTType(filenameExtension: ext) ?? .data)]
        panel.nameFieldStringValue =
            (currentURL?.deletingPathExtension().lastPathComponent ?? settings.imported?.title
                ?? (isExample ? exampleTitle : activeTab.untitled)) + "."
            + ext
        if ext == "tex", settings.imported != nil {
            panel.nameFieldStringValue = String(panel.nameFieldStringValue.dropLast(4)) + "-MuX.tex"
        }
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }
    @objc func saveAs() { _ = save(to: nil) }
    @objc func saveFile() { _ = save(to: currentURL) }
    func save(to target: URL?) -> Bool {
        if !settleDraft() { return false }
        paper.finishCell()
        guard let url = target ?? destination("mux") else { return false }
        if let other = document(at:url), other !== activeTab {
            showError(Problem("다른 탭에 열려 있는 문서입니다. 다른 이름으로 저장하세요."))
            return false
        }
        do {
            let doc = current
            try JSONEncoder().encode(doc).write(to: url, options: .atomic)
            rememberFile(url)
            currentURL = url
            initial = doc
            updated = false
            updateName()
            return true
        } catch {
            showError(error)
            return false
        }
    }
    @objc func pdf() {
        guard settleDraft() else { return }
        paper.finishCell()
        guard ready, let data = paper.layoutPDF?.data else {
            report()
            return
        }
        guard let url = destination("pdf") else { return }
        do { try data.write(to: url, options: .atomic) } catch { showError(error) }
    }
    @objc func tex() {
        guard settleDraft() else { return }
        paper.finishCell()
        do {
            var engine = TeX(
                settings: settings, tokens: current.tokens(custom: paper.custom), library: library, mapping: false)
            guard let url = destination("tex") else { return }
            engine.planBibliography(in: url.deletingLastPathComponent())
            let source = try engine.source()
            if let profile = settings.profile,
                profile.resources.keys.contains(where: { $0.lowercased() == url.lastPathComponent.lowercased() })
            {
                throw Problem("파일 이름이 내장 파일과 같습니다. 다른 이름을 선택하세요.")
            }
            try engine.writeAssets(to: url.deletingLastPathComponent(), source: source)
            try source.write(to: url, atomically: true, encoding: .utf8)
        } catch { showError(error) }
    }
}
