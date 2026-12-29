import AppKit

// Keep the TextKit view and its undo stack alive. Switching tabs must never
// serialize, flatten or reload a live document.
final class DocumentTab {
    let paper = Paper(frame: NSRect(x: 0, y: 0, width: 800, height: 1100))
    let untitled: String
    var filename: String
    var currentURL: URL?
    var importURL: URL?
    var settings = Settings()
    var initial = MuXDocument()
    var updated = false
    var isExample = false
    var compileCache = CompileCache()
    var formatMetrics: PageMetrics?
    var ready = false
    var manual = false
    var message = ""
    var origin = NSPoint.zero
    var sideOrigin = NSPoint.zero
    var status = ""
    var statusColor: NSColor?
    var toolTab = 0

    init(_ number: Int) {
        untitled = number == 1 ? "무제" : "무제 \(number)"
        filename = untitled
    }

    func dispose() {
        paper.cursorTimer?.invalidate()
        paper.undoManager?.removeAllActions()
        paper.layoutPDF = nil
        paper.rasters.removeAll()
    }
}

extension Editor {
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { paper.undoManager }

    func document(at url: URL) -> DocumentTab? {
        let target = url.standardizedFileURL.resolvingSymlinksInPath()
        return documents.first {
            ($0.currentURL ?? $0.importURL)?.standardizedFileURL.resolvingSymlinksInPath() == target
        }
    }

    func enqueueOpen(_ urls: [URL]) {
        guard paper.commandInput?.finish(true) != false else { return }
        openQueue += urls.filter { $0.isFileURL && ["mux","tex"].contains($0.pathExtension.lowercased()) }
        openNextDocument()
    }
    func openNextDocument() {
        guard !opening, !openQueue.isEmpty else { return }
        guard NSApp.modalWindow == nil && window.attachedSheet == nil else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.openNextDocument() }
            return
        }
        let url = openQueue.removeFirst()
        opening = true
        let done = { [weak self] in
            DispatchQueue.main.async {
                self?.opening = false
                self?.openNextDocument()
            }
        }
        if let existing = document(at: url) {
            activateTab(existing)
        } else if url.pathExtension.lowercased() == "tex" {
            importTeX(url, completion: done)
            return
        } else {
            openURL(url)
        }
        done()
    }

    private func finishTabEditing() {
        finder.dismiss(restore: false)
        if paper.hasMarkedText() { paper.unmarkText() }
        paper.bandEditor?.finish(true)
        paper.finishCell()
        window.makeFirstResponder(paper)
        paper.breakUndoCoalescing()
    }
    private func detachTab() {
        finishTabEditing()
        activeTab.origin = scroll.contentView.bounds.origin
        activeTab.sideOrigin = sidebar.contentView.bounds.origin
        activeTab.status = status.stringValue
        activeTab.statusColor = status.textColor
        activeTab.toolTab = toolTab
        // Results from a suspended job must not land in the next tab.
        revision += 1
        pending?.cancel()
        compileTicket?.cancel()
        compileTicket = nil
        pending = nil
        paper.rasters.removeAll()
        window.makeFirstResponder(nil)
        scroll.documentView = nil
        recordedStyle = nil
        contextKey = ""
        toolbarBox = nil
        activeDocumentKey = []
        fontProfile = nil
    }
    private func restoreControls() {
        zoomLabel.stringValue = "\(Int(round(paper.zoom*100)))%"
        modeTool.title = manual ? "수동 조판" : "자동 조판"
        modeTool.selected = !manual
        modeTool.update()
        toolTab = activeTab.toolTab
        if let commands = NSApp.mainMenu?.item(withTitle: "명령")?.submenu {
            commands.item(withTitle: "여백에 조판 명령 표시")?.state = paper.showCommands ? .on : .off
        }
    }
    func addDocument(_ value: MuXDocument, url: URL?, example: Bool = false, reuseBlank: Bool = true) {
        if let url, let match = document(at: url) {
            activateTab(match)
            return
        }
        guard paper.commandInput?.finish(true) != false else { return }
        if let url { rememberFile(url) }
        if documents.isEmpty {
            hideWelcome()
            documents = [activeTab]
            nextNumber += 1
            configurePaper()
            arrange()
            restoreControls()
            load(value, url: url, example: example)
            return
        }
        finishTabEditing()
        let blank =
            reuseBlank && !updated && !isExample && currentURL == nil && importURL == nil
            && paper.string.isEmpty && paper.undoManager?.canUndo != true && paper.undoManager?.canRedo != true
        if !blank {
            detachTab()
            activeTab = DocumentTab(nextNumber)
            nextNumber += 1
            documents.append(activeTab)
            configurePaper()
        }
        restoreControls()
        load(value, url: url, example: example)
    }
    func activateTab(_ tab: DocumentTab) {
        guard tab !== activeTab, documents.contains(where: { $0 === tab }) else { return }
        guard paper.commandInput?.finish(true) != false else { return }
        detachTab()
        activeTab = tab
        scroll.documentView = paper
        restoreControls()
        fontProfile = settings.classProfile
        inheritsHangul = settings.hasHangulFont
        activeDocumentKey = settings.files
        makeSide(reset: true)
        sidebar.contentView.scroll(to: tab.sideOrigin)
        status.stringValue = tab.status
        status.textColor = tab.statusColor
        updateName()
        paper.reframe()
        scroll.contentView.scroll(to: tab.origin)
        window.makeFirstResponder(paper)
        if !ready && (!manual || paper.layoutPDF == nil) { schedule() }
        paper.needsDisplay = true
        syncTools()
        pageCount()
        window.invalidateCursorRects(for: paper)
    }
    func cycleTab(_ offset: Int) {
        guard documents.count > 1, let i = documents.firstIndex(where: { $0 === activeTab }) else { return }
        activateTab(documents[(i + offset + documents.count) % documents.count])
    }
    @objc func previousTab() { cycleTab(-1) }
    @objc func nextTab() { cycleTab(1) }
    @objc func closeCurrentTab() { closeTab(activeTab) }
    func closeTab(_ tab: DocumentTab) {
        guard let i = documents.firstIndex(where: { $0 === tab }) else { return }
        guard paper.commandInput?.finish(true) != false else { return }
        let previous = activeTab
        if tab.updated || previous === tab {
            activateTab(tab)
            guard allowDiscard() else {
                activateTab(previous)
                return
            }
        }
        if documents.count == 1 {
            detachTab()
            documents.removeAll()
            tab.dispose()
            activeTab = DocumentTab(nextNumber)
            showWelcome()
            return
        }
        if activeTab === tab {
            let next = previous !== tab ? previous : documents[i + 1 < documents.count ? i + 1 : i - 1]
            activateTab(next)
        }
        documents.remove(at: i)
        tab.dispose()
        updateName()
    }
    func confirmAllDocuments() -> Bool {
        if agentPanel != nil { return false }
        if confirmedClose || documents.isEmpty { return true }
        guard paper.commandInput?.finish(true) != false else { return false }
        let previous = activeTab
        finishTabEditing()
        for item in documents where item.updated {
            activateTab(item)
            if !allowDiscard() {
                activateTab(previous)
                return false
            }
        }
        confirmedClose = true
        return true
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { confirmAllDocuments() }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        confirmAllDocuments() ? .terminateNow : .terminateCancel
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func arrangeTitle() {
        let w = header.bounds.width
        guard w > 260, let index = documents.firstIndex(where: { $0 === activeTab }) else { return }
        let signature =
            "\(Int(w))|\(index)|"
            + documents.map {
                "\(ObjectIdentifier($0))\($0.filename)\($0.updated)"
            }.joined(separator: "|")
        guard tabStamp != signature else { return }
        tabStamp = signature
        tabStrip.subviews.forEach { $0.removeFromSuperview() }
        header.put(tabStrip, 78, 7, w - 88, 37)
        let available = max(155, min(w - 173, w * 0.73))
        let capacity = max(1, Int(available / 142))
        let visible = min(capacity, documents.count)
        let first = min(max(index - visible / 2, 0), documents.count - visible)
        let width = min(203, floor(available / CGFloat(visible)))
        var x: CGFloat = 0
        for i in first..<(first + visible) {
            let tab = documents[i]
            let active = tab === activeTab
            let name = tab.filename + (tab.updated ? "  ·" : "")
            let path = (tab.currentURL ?? tab.importURL)?.path ?? tab.filename
            let tile = tabStrip.put(Panel(active ? ink("E5DCF8") : .clear, radius: 5), x, 1, width - 5, 34)
            let button = tile.put(
                Tool("", path, name) { [weak self, weak tab] in
                    if let tab { self?.activateTab(tab) }
                }, 2, 1, width - 37, 32)
            button.font = .systemFont(ofSize: 13, weight: active ? .semibold : .medium)
            button.cell?.lineBreakMode = .byTruncatingMiddle
            button.update()
            button.identifier = NSUserInterfaceItemIdentifier("DocumentTab\(i)")
            let close = tile.put(
                Tool("xmark", tab.filename + " 닫기") { [weak self, weak tab] in
                    if let tab { self?.closeTab(tab) }
                }, width - 34, 4, 25, 26)
            close.image = symbol("xmark", "탭 닫기", 10)
            x += width
        }
        _ = tabStrip.put(Tool("plus", "새 탭  ⌘T") { [weak self] in self?.newFile() }, x, 3, 30, 30)
        x += 32
        if visible < documents.count {
            let all = Tool("chevron.down", "열린 모든 문서") {}
            all.tap = { [weak self, weak all] in
                guard let self, let all else { return }
                let list = NSMenu()
                for tab in self.documents {
                    let item = list.option(tab.filename + (tab.updated ? "  ·" : "")) { self.activateTab(tab) }
                    item.state = tab === self.activeTab ? .on : .off
                    item.toolTip = (tab.currentURL ?? tab.importURL)?.path
                }
                list.popUp(positioning: nil, at: NSPoint(x: 0, y: all.bounds.maxY), in: all)
            }
            tabStrip.put(all, x, 3, 28, 30)
            x += 30
        }
        tabStrip.put(pathLabel, x + 9, 9, max(0, tabStrip.bounds.width - x - 21), 18)
    }
}
