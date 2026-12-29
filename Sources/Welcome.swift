import AppKit

private final class StartView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    weak var editor: Editor?
    func files(_ info: NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { ["tex", "mux"].contains($0.pathExtension.lowercased()) }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        files(sender).isEmpty ? [] : .copy
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = files(sender)
        guard !urls.isEmpty else { return false }
        editor?.enqueueOpen(urls)
        return true
    }
}

extension Editor {
    func rememberFile(_ url: URL) {
        recentFiles.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        recentFiles = Array(([url] + recentFiles).prefix(6))
    }

    func hideWelcome() {
        welcome?.removeFromSuperview()
        welcome = nil
        for view in [header, bar, footer, side, inserts, scroll] { view.isHidden = false }
        installMenu()
    }

    func showWelcome() {
        tabStamp = ""
        tabStrip.subviews.forEach { $0.removeFromSuperview() }
        for view in [header, bar, footer, side, inserts, scroll] { view.isHidden = true }
        installMenu(welcome: true)
        window.title = "MuX"
        window.isDocumentEdited = false
        let start = StartView(frame: root.bounds)
        start.autoresizingMask = [.width, .height]
        start.registerForDraggedTypes([.fileURL])
        start.editor = self
        start.wantsLayer = true
        start.layer?.backgroundColor = ink("F7F5FB").cgColor
        welcome = start
        root.addSubview(start)
        let box = start.put(Panel(.clear), floor((start.bounds.width-720)/2),
                            floor((start.bounds.height-390)/2), 720, 404)
        box.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        let logo = box.put(NSImageView(), 1, -8, 78, 78)
        logo.image = NSApp.applicationIconImage
        box.put(label("MuX", 31, .semibold), 88, 0, 240, 38)
        box.put(label("Manage your TeX", 14, .regular, muted), 89, 38, 265, 21)
        box.put(label("시작", 18, .semibold), 10, 106, 245, 26)
        box.put(label("최근 문서", 18, .semibold), 359, 106, 310, 26)
        box.put(Panel(edge), 310, 109, 1, 236)
        func row(_ n: Int, _ icon: String, _ text: String, _ key: String, _ action: @escaping () -> Void) {
            let button = box.put(Tool("", text, action: action), 0, CGFloat(146+47*n), 265, 42)
            let glyph = button.put(NSImageView(), 12, 11, 20, 20)
            glyph.image = symbol(icon, text, 16)
            glyph.contentTintColor = accentInk
            button.put(label(text, 15, .medium, accentInk), 44, 11, 150, 21)
            button.put(label(key, 13, .regular, muted), 201, 12, 52, 18).alignment = .right
        }
        row(0, "doc.badge.plus", "새 문서", "⌘N") { [weak self] in self?.newFile() }
        row(1, "folder", "파일 열기…", "⌘O") { [weak self] in self?.openFile() }
        row(2, "chevron.left.forwardslash.chevron.right", "LaTeX 가져오기…", "⇧⌘O") { [weak self] in self?.chooseTeX() }
        let files = recentFiles.filter { FileManager.default.fileExists(atPath: $0.path) }.prefix(4)
        if files.isEmpty {
            box.put(label("아직 연 문서가 없습니다.", 14, .regular, muted), 359, 156, 339, 22)
            box.put(label("여기로 .mux 또는 .tex 파일을 끌어오세요.", 14, .regular, muted), 359, 182, 348, 22)
        }
        for (n, url) in files.enumerated() {
            let row = box.put(Tool("", url.path) { [weak self] in self?.enqueueOpen([url]) },
                              347, CGFloat(140+55*n), 370, 53)
            row.put(label(url.lastPathComponent, 14, .semibold, accentInk), 12, 6, 346, 20).lineBreakMode = .byTruncatingMiddle
            let path = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            row.put(label(path, 12, .regular, muted), 12, 28, 346, 17).lineBreakMode = .byTruncatingMiddle
        }
        window.makeFirstResponder(start)
    }
}
