import AppKit

extension Editor {
    @objc func openAgent() {
        guard !documents.isEmpty, window.attachedSheet == nil, agentPanel == nil,
              settleDraft() else { return }
        paper.finishCell()
        if paper.hasMarkedText() { paper.unmarkText() }
        if paper.editingMath != nil { paper.editingMath = nil; schedule() }
        let panel = AgentPanel(editor:self)
        agentPanel = panel
        window.beginSheet(panel.window) { [weak self] _ in
            guard let self else { return }
            self.agentPanel = nil
            self.window.makeFirstResponder(self.paper)
        }
        panel.window.makeFirstResponder(panel.input)
    }

    // Restore a single tab's complete attributed document and profile in one
    // undo operation. Keep the tab, file identity, prior undo history and zoom.
    func commitAgent(_ doc: MuXDocument, selection: NSRange, tab: DocumentTab, cache: CompileCache = CompileCache()) {
        guard activeTab === tab else { return }
        let prior = current
        let previousSelection = paper.selectedRange()
        paper.breakUndoCoalescing()
        if let undo = paper.undoManager {
            undo.separateDocumentAction()
            undo.registerUndo(withTarget:paper) { [weak self,weak tab] _ in
                if let tab { self?.commitAgent(prior, selection:previousSelection,tab:tab) }
            }
            undo.setActionName("에이전트 편집")
        }
        settings = doc.settings
        paper.picks = []
        paper.editingMath = nil
        paper.selectedSpan = Span(0,0)
        paper.photoIndex = 0
        paper.textStorage?.setAttributedString(doc.attributed)
        paper.setSelectedRange(selection)
        paper.anchor = selection.location
        paper.typingAttributes = (doc.string.isEmpty ? Style.body : paper.style(max(0,selection.location-1))).attrs
        paper.waitingForCaret = true
        compileCache = cache
        formatMetrics = nil
        activeDocumentKey = []
        contextKey = ""
        makeSide()
        schedule(force:true)
    }
}

private final class AgentWindow: NSPanel {
    var cancelAction: (() -> Void)?
    var runAction: (() -> Void)?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown && (firstResponder as? NSTextView)?.hasMarkedText() != true {
            if event.keyCode == 53 { cancelAction?(); return }
            if [36,76].contains(event.keyCode) && event.modifierFlags.contains(.command) { runAction?(); return }
        }
        super.sendEvent(event)
    }
}

final class AgentPanel {
    private unowned let editor: Editor
    private let tab: DocumentTab
    private let snapshot: MuXDocument
    private let range: NSRange
    private let typing: Style
    private let metrics: PageMetrics?
    let window: NSPanel
    private let host = Panel(ink("FAF9FD"))
    let input: NSTextView
    let output: NSTextView
    private let inputScroll, outputScroll: NSScrollView
    private let heading = label("문서 에이전트",19,.bold)
    private let subtitle = label("",12,.regular,muted)
    private let extras = Panel(.clear)
    let includeStyles = NSButton(checkboxWithTitle:"내장 .sty 코드 포함",target:nil,action:nil)
    private let spinner = NSProgressIndicator()
    private let status = label("",12,.medium,muted)
    private let primary = Tool("", "실행", "제안 받기") {}
    private let cancel = Tool("","닫기","닫기") {}
    private let auxiliary = Tool("","전송 내용 확인","전송 내용 확인") {}
    private let notice = label("",12,.regular,muted)
    private(set) var candidate: AgentCandidate?
    private var ticket: CompileTicket?
    private var previewingContext = false
    private var summary = ""

    init(editor: Editor) {
        self.editor = editor
        tab = editor.activeTab
        snapshot = editor.current
        range = editor.paper.selectedRange()
        typing = editor.paper.active
        metrics = editor.formatMetrics
        let panel = AgentWindow(contentRect: NSRect(x:0,y:0,width:680,height:494),
                               styleMask:[.titled,.fullSizeContentView],backing:.buffered,defer:false)
        window = panel
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.title = "MuX 문서 에이전트"
        window.contentView = host
        (inputScroll,input) = editor.codeEditor("",width:626,height:140)
        (outputScroll,output) = editor.codeEditor("",width:626,height:266)
        input.font = .systemFont(ofSize:15)
        input.identifier = NSUserInterfaceItemIdentifier("AgentPrompt")
        input.setAccessibilityLabel("편집 요청")
        output.isEditable = false
        output.identifier = NSUserInterfaceItemIdentifier("AgentReview")
        for scroll in [inputScroll,outputScroll] {
            scroll.borderType = .noBorder
            scroll.wantsLayer = true
            scroll.layer?.borderWidth = 1
            scroll.layer?.borderColor = edge.cgColor
            scroll.layer?.cornerRadius = 5
        }
        host.put(heading,26,22,488,26)
        host.put(subtitle,26,51,600,18)
        let brand = host.put(label("Codex CLI",12,.regular,muted),530,29,122,22)
        brand.alignment = .right
        host.put(inputScroll,26,86,628,140)
        host.put(outputScroll,26,86,628,269)
        host.put(extras,26,234,628,128)
        extras.put(label("요청 예시",12,.medium,muted),0,4,110,20)
        let samples = [
            ("글쓰기", "커서 위치에 이 문서의 서론을 한 문단 작성해 줘."),
            ("문장 다듬기", "선택한 문장을 더 간결하고 자연스럽게 다듬어 줘. 수식과 인용은 유지해 줘."),
            ("문서 설정", "A4 용지, 사방 여백 22mm, 줄간격 1.3배로 설정해 줘."),
            ("스타일·패키지", "Preamble에 booktabs 패키지를 추가하고, 캡션은 작고 굵게 표시해 줘.")]
        var x: CGFloat = 0
        for (name, example) in samples {
            let w = (name as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:13)]).width + 45
            let b = extras.put(Tool("", example, name) { [weak input] in
                input?.string = example
                input?.window?.makeFirstResponder(input)
                input?.setSelectedRange(NSRange(location:example.utf16.count,length:0))
            },x,30,w,30)
            b.layer?.borderWidth = 1
            b.layer?.borderColor = edge.cgColor
            x += w+8
        }
        extras.put(includeStyles,0,76,190,24)
        includeStyles.state = .off
        extras.put(label("선택하면 이 문서의 스타일 코드도 전송하고 수정할 수 있습니다.",12,.regular,muted),188,80,440,20)
        host.put(notice,26,371,628,21)
        host.put(Panel(edge),0,405,680,1)
        host.put(spinner,26,428,18,18)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        host.put(status,52,428,360,20)
        host.put(auxiliary,22,422,142,32)
        host.put(cancel,432,420,74,36)
        host.put(primary,513,420,141,36)
        primary.strong = true
        primary.tap = { [weak self] in self?.run() }
        cancel.tap = { [weak self] in self?.back() }
        auxiliary.tap = { [weak self] in self?.context() }
        panel.cancelAction = { [weak self] in self?.back() }
        panel.runAction = { [weak self] in self?.run() }
        edit()
    }

    var request: AgentRequest {
        AgentRequest(doc:snapshot,selection:range,typing:typing,metrics:metrics,shareStyles:includeStyles.state == .on)
    }
    func edit() {
        cancel.frame.origin.x = 432
        previewingContext = false
        candidate = nil
        heading.stringValue = "문서 에이전트"
        let scope = range.length == 0 ? "현재 커서" : "선택한 글 \( (snapshot.string as NSString).substring(with:range).count )자"
        subtitle.stringValue = tab.filename + "    ·    " + scope + "    ·    ⌘Return으로 요청"
        notice.stringValue = "Codex에 보낼 본문과 문서 설정, Preamble은 전송 전에 확인할 수 있습니다."
        inputScroll.isHidden = false
        extras.isHidden = false
        outputScroll.isHidden = true
        auxiliary.isHidden = false
        primary.isHidden = false
        status.stringValue = ""
        controls("제안 받기","닫기")
        window.makeFirstResponder(input)
    }
    private func controls(_ go: String, _ stop: String) {
        primary.title = go
        primary.update()
        primary.setAccessibilityLabel(go)
        cancel.title = stop
        cancel.update()
        cancel.setAccessibilityLabel(stop)
    }
    private func show(_ description: String, _ body: String, _ hint: String, error: Bool = false) {
        heading.stringValue = description
        notice.stringValue = hint
        subtitle.stringValue = tab.filename
        inputScroll.isHidden = true
        extras.isHidden = true
        outputScroll.isHidden = false
        auxiliary.isHidden = true
        primary.isHidden = candidate == nil
        output.string = body
        output.textColor = error ? ink("992F30") : dark
        output.setSelectedRange(NSRange(location:0,length:0))
        output.scrollRangeToVisible(output.selectedRange())
        controls("조판 후 적용","돌아가기")
        cancel.frame.origin.x = primary.isHidden ? 580 : 424
        window.makeFirstResponder(output)
    }
    func context() {
        do {
            previewingContext = true
            show("전송 내용 확인",String(decoding:try request.prompt(input.string.trimmedTeX),as:UTF8.self),
                 "문서와 함께 전송할 편집 지침 및 요청입니다. 아직 전송하지 않았습니다.")
        } catch { problem(error) }
    }
    private func progress(_ task: CompileTicket?, _ message: String = "") {
        ticket = task
        let busy = task != nil
        status.stringValue = message
        primary.isEnabled = !busy
        auxiliary.isHidden = busy || inputScroll.isHidden
        input.isEditable = !busy
        extras.isHidden = busy || inputScroll.isHidden
        if busy {
            spinner.startAnimation(nil)
            controls(primary.title,"중지")
        } else { spinner.stopAnimation(nil) }
    }
    private func problem(_ error: Error) {
        progress(nil)
        candidate = nil
        show("변경을 적용하지 않았습니다",error.localizedDescription,"요청을 수정하거나 취소할 수 있습니다.",error:true)
    }
    func back() {
        if let task = ticket {
            task.cancel()
            progress(nil)
            if candidate != nil { controls("조판 후 적용","돌아가기"); return }
            edit()
        } else if !outputScroll.isHidden {
            edit()
        } else {
            editor.window.endSheet(window)
        }
    }
    func review(_ plan: AgentPlan) {
        do {
            let proposal = try request.candidate(plan,library:editor.library)
            candidate = proposal
            summary = plan.summary
            show("변경 검토  ·  \(plan.changes.count)건",summary+"\n\n"+proposal.review,
                 "원문과 제안을 확인하세요. 조판이 성공하면 한 번에 적용합니다. ⌘Z로 되돌릴 수 있습니다.")
        } catch { problem(error) }
    }
    func run() {
        guard ticket == nil, !previewingContext else { return }
        if let candidate { validate(candidate); return }
        guard outputScroll.isHidden else { return }
        let text = input.string.trimmedTeX
        guard !text.isEmpty, text.utf8.count <= 24000 else {
            notice.stringValue = "편집할 내용을 입력하세요. 요청은 24 KB 이내로 작성하세요."
            window.makeFirstResponder(input)
            return
        }
        do {
            let data = try request.prompt(text)
            let task = CompileTicket()
            progress(task,"Codex에서 제안을 작성하고 있습니다…")
            DispatchQueue.global(qos:.userInitiated).async { [weak self] in
                let result = Result { try CodexBridge.run(data,ticket:task) }
                DispatchQueue.main.async {
                    guard let self, self.ticket === task else { return }
                    self.progress(nil)
                    do { self.review(try result.get()) } catch { self.problem(error) }
                }
            }
        } catch { problem(error) }
    }
    private func validate(_ candidate: AgentCandidate) {
        let doc = candidate.document
        let engine = TeX(settings:doc.settings,tokens:doc.tokens(custom:doc.settings.classProfile.declarations()),library:editor.library)
        let task = CompileTicket()
        let cache = CompileCache()
        progress(task,"변경한 문서를 조판하고 있습니다…")
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result = Result { try engine.render(cache:cache,ticket:task) }
            DispatchQueue.main.async {
                guard let self, self.ticket === task else { return }
                self.progress(nil)
                do {
                    let layout = try result.get()
                    if layout.warnings.contains("정의되지 않아") { throw Problem(layout.warnings) }
                    guard self.tab === self.editor.activeTab, self.snapshot == self.editor.current else {
                        throw Problem("요청 후 원본 문서가 바뀌었습니다. 최신 내용으로 다시 요청하세요.")
                    }
                    self.editor.commitAgent(doc,selection:candidate.selection,tab:self.tab,cache:cache)
                    self.editor.window.endSheet(self.window)
                } catch { self.problem(error) }
            }
        }
    }
}
