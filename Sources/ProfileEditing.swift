import AppKit

extension UndoManager {
    // A preceding text edit may still be in AppKit's open event group,
    // especially after a modal panel. The next document action gets its own undo.
    func separateDocumentAction() {
        if !isUndoing && !isRedoing && groupsByEvent && groupingLevel == 1 {
            endUndoGrouping()
            beginUndoGrouping()
        }
    }
}

private final class ProfileCheck {
    let ticket = CompileTicket()
    let cache = CompileCache()
    private let lock = NSLock()
    private var result: Result<Layout, Error>?
    func run(_ engine: TeX) {
        let value = Result { try engine.render(cache: cache, ticket: ticket) }
        lock.lock()
        result = value
        lock.unlock()
    }
    var outcome: Result<Layout, Error>? {
        lock.lock()
        defer { lock.unlock() }
        return result
    }
}
extension Editor {
    var hasDraft: Bool {
        guard let preEditor else { return false }
        return preEditor.string != settings.classProfile.source
    }
    func settleDraft() -> Bool {
        guard paper.commandInput?.finish(true) != false else { return false }
        paper.bandEditor?.finish(true)
        guard hasDraft else { return true }
        let a = NSAlert()
        a.messageText = "Preamble의 변경 사항을 적용할까요?"
        a.informativeText = "적용하지 않은 Preamble이 있습니다."
        a.addButton(withTitle: "변경 적용")
        a.addButton(withTitle: "취소")
        a.addButton(withTitle: "변경 버리기")
        switch a.runModal() {
        case .alertFirstButtonReturn: return applyDraft()
        case .alertThirdButtonReturn:
            preEditor?.string = settings.classProfile.source
            return true
        default: return false
        }
    }
    func applyDraft() -> Bool {
        guard hasDraft, let source = preEditor?.string else { return true }
        var next = settings.classProfile
        next.source = source
        return applyProfile(next)
    }
    // Test the *entire* candidate on a separate queue. Only a successful
    // compile can replace the active profile or enter the document undo stack.
    @discardableResult func applyProfile(
        _ candidate: ClassProfile, supplement: [String: Data] = [:], replacing: Bool = false
    ) -> Bool {
        do {
            let p = try candidate.parsed()
            guard replacing || p.cls == settings.cls else {
                throw Problem("클래스 교체는 파일 → 문서 클래스 변경…에서 진행하세요. 클래스 옵션은 Preamble 수정에서 수정할 수 있습니다.")
            }
            let resolved = try library.prepared(candidate, supplement: supplement)
            if resolved == settings.profile { return true }
            paper.finishCell()
            var next = settings
            try next.install(resolved)
            let doc = current
            let engine = TeX(settings: next, tokens: doc.tokens(custom: resolved.declarations()), library: library)
            let check = ProfileCheck()
            let a = NSAlert()
            a.messageText = "문서 설정을 확인하는 중…"
            a.informativeText = "변경한 양식으로 전체 문서를 조판합니다."
            let progress = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: 290, height: 14))
            progress.isIndeterminate = true
            progress.startAnimation(nil)
            a.accessoryView = progress
            a.addButton(withTitle: "취소")
            DispatchQueue.global(qos: .userInitiated).async { check.run(engine) }
            let poll = Timer(timeInterval: 0.05, repeats: true) { _ in
                if check.outcome != nil && NSApp.modalWindow === a.window { NSApp.stopModal(withCode: .OK) }
            }
            RunLoop.main.add(poll, forMode: .modalPanel)
            let code = a.runModal()
            poll.invalidate()
            guard code == .OK, let result = check.outcome else {
                check.ticket.cancel()
                return false
            }
            _ = try result.get()
            guard settings == doc.settings else { throw Problem("검사 중 문서가 변경되었습니다. 다시 적용하세요.") }
            commitProfile(resolved, cache: check.cache)
            return true
        } catch {
            let a = NSAlert()
            a.alertStyle = .warning
            a.messageText = "변경 사항을 적용할 수 없습니다"
            a.informativeText = "이전 설정을 유지했습니다.\n\n" + String(error.localizedDescription.suffix(950))
            a.addButton(withTitle: "확인")
            a.runModal()
            return false
        }
    }
    func commitProfile(_ profile: ClassProfile, cache: CompileCache = CompileCache()) {
        let previous = settings.classProfile
        do { try settings.install(profile) } catch {
            showError(error)
            return
        }
        paper.breakUndoCoalescing()
        if let undo = paper.undoManager {
            undo.separateDocumentAction()
            undo.registerUndo(withTarget: self) { editor in editor.commitProfile(previous) }
            undo.setActionName("문서 설정 변경")
        }
        formatMetrics = nil
        compileCache = cache
        activeDocumentKey = []
        makeSide()
        window.makeFirstResponder(paper)
        schedule(force: true)
    }
    @objc func changeClass() {
        guard settleDraft() else { return }
        let list = library.entries.filter(\.isClass)
        var rows = list.map { LibraryRow(title: $0.name, info: $0.file + "  ·  " + ($0.description ?? "저장한 클래스")) }
        let standards = library.all.filter(\.cls)
        rows += standards.map { LibraryRow(title: $0.name, info: $0.desc) }
        guard
            let i = LibraryPicker().choose(
                rows, title: "문서 클래스 변경", hint: "저장한 설정을 복사해 이 문서의 새 시작점으로 사용합니다.", button: "다음")
        else { return }
        do {
            let profile = try i < list.count ? list[i].profile() : ClassProfile.base(standards[i - list.count].name)
            let name = rows[i].title
            let a = NSAlert()
            a.alertStyle = .warning
            a.messageText = "현재 클래스를 ‘\(name)’ 양식으로 교체할까요?"
            a.informativeText =
                "현재 클래스에서 편집한 내용, 추가한 스타일과 패키지, 클래스 옵션 및 Preamble이 모두 교체됩니다. 본문과 직접 지정한 글자 서식은 유지합니다.\n\n기존 설정이 필요하면 먼저 라이브러리에 저장하세요."
            a.addButton(withTitle: "취소")
            a.addButton(withTitle: "클래스 교체")
            a.addButton(withTitle: "저장 후 교체…")
            let response = a.runModal()
            guard
                response == .alertSecondButtonReturn
                    || (response == .alertThirdButtonReturn && offerLibrary(importing: false, requireClass: true))
            else { return }
            _ = applyProfile(profile, replacing: true)
        } catch { showError(error) }
    }
}
