import AppKit
import UniformTypeIdentifiers

let dark = ink("2F2B3B")
let muted = ink("726D80")
let edge = ink("DFDBE9")
final class Panel: NSView {
    override var isFlipped: Bool { true }
    var onResize: (() -> Void)?
    override func layout() {
        super.layout()
        onResize?()
    }
    init(_ color: NSColor = .white, radius: CGFloat = 0) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = color.cgColor
        layer?.cornerRadius = radius
    }
    required init?(coder: NSCoder) { fatalError() }
}
extension NSView {
    @discardableResult func put<T: NSView>(_ view: T, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> T {
        view.frame = NSRect(x: x, y: y, width: w, height: h)
        if view.superview !== self { addSubview(view) }
        return view
    }
}
func label(_ value: String, _ size: CGFloat = 13, _ weight: NSFont.Weight = .regular, _ color: NSColor = dark)
    -> NSTextField
{
    let field = NSTextField(labelWithString: value)
    field.font = .systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.lineBreakMode = .byTruncatingTail
    return field
}
func symbol(_ name: String, _ title: String, _ size: CGFloat = 15) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: title)?.withSymbolConfiguration(
        .init(pointSize: size, weight: .medium))
}
final class Tool: NSButton {
    var tap: (() -> Void)?
    var selected = false { didSet { if oldValue != selected { update() } } }
    var strong = false { didSet { update() } }
    var hovered = false { didSet { update() } }
    var tracking: NSTrackingArea?
    var line: Panel?
    init(_ icon: String, _ hint: String, _ caption: String = "", action: @escaping () -> Void) {
        super.init(frame: .zero)
        toolTip = hint
        setAccessibilityLabel(hint)
        if !icon.isEmpty { image = symbol(icon, hint) }
        title = caption
        font = .systemFont(ofSize: 13, weight: .medium)
        imagePosition = caption.isEmpty ? .imageOnly : .imageLeft
        if icon.isEmpty { imagePosition = .noImage }
        isBordered = false
        setButtonType(.momentaryChange)
        wantsLayer = true
        layer?.cornerRadius = 4
        tap = action
        target = self
        self.action = #selector(runAction)
        update()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc func runAction() { tap?() }
    override func draw(_ dirtyRect: NSRect) {
        guard !title.isEmpty, let icon = image else {
            super.draw(dirtyRect)
            return
        }
        let text = attributedTitle
        let w = min(text.size().width, bounds.width - 34)
        let x = floor((bounds.width - w - 20) / 2)
        let iconRect = NSRect(x: x, y: floor((bounds.height - 16) / 2), width: 16, height: 16)
        let tinted = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            icon.draw(in: rect)
            (self.contentTintColor ?? dark).setFill()
            rect.fill(using: .sourceIn)
            return true
        }
        tinted.draw(in: iconRect)
        text.draw(
            in: NSRect(
                x: x + 20, y: floor((bounds.height - text.size().height) / 2), width: w + 1,
                height: text.size().height))
    }
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self,
            userInfo: nil)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    func update() {
        layer?.backgroundColor =
            (strong
            ? (hovered ? ink("513879") : accentInk) : selected ? ink("E7DFF8") : hovered ? ink("EFEAF8") : .clear)
            .cgColor
        let fg: NSColor = strong ? .white : selected ? accentInk : dark
        contentTintColor = fg
        if !title.isEmpty {
            attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: fg, .font: font!])
        }
    }
    func swatch(_ hex: String) {
        if line == nil { line = put(Panel(.clear, radius: 1), 7, 25, 17, 3) }
        line?.layer?.backgroundColor = ink(hex.isEmpty ? "FFCF44" : hex).cgColor
    }
}

final class Editor: NSObject, NSApplicationDelegate, NSWindowDelegate, NSComboBoxDelegate {
    var window: NSWindow!
    lazy var finder = FindController()
    let root = Panel(), header = Panel(ink("F6F3FB")), bar = Panel(ink("FCFBFE")), footer = Panel(), side = Panel()
    let sidebar = NSScrollView(), content = Panel(), scroll = NSScrollView()
    var activeTab = DocumentTab(1)
    var documents = [DocumentTab]()
    var welcome: NSView?
    var agentPanel: AgentPanel?
    lazy var agentButton = Tool("text.bubble", "문서 에이전트  ⌘J", "에이전트") { [weak self] in self?.openAgent() }
    var recentFiles = [URL]()
    var nextNumber = 2
    var openQueue = [URL]()
    var opening = false
    var confirmedClose = false
    var tabStamp = ""
    let tabStrip = Panel(.clear)
    var paper: Paper { activeTab.paper }
    let title = label("무제", 14, .semibold)
    let status = label("준비 중", 12, .medium, muted), count = label("", 12, .regular, muted)
    let zoomLabel = label("120%", 12, .medium)
    var sideButton: Tool!, statusButton: Tool!, zoomIn: Tool!, zoomOut: Tool!, fit: Tool!
    let pathLabel = label("", 12, .regular, muted)
    let koreanPicker = NSPopUpButton()
    var importURL: URL? { get { activeTab.importURL } set { activeTab.importURL = newValue } }
    var inheritsHangul = false
    var fontProfile: ClassProfile?
    var face = NSPopUpButton(), size = NSComboBox()
    var styles = [Tool](), alignment = [Tool](), color: Tool!, bg: Tool!
    var library = Library.load()
    var settings: Settings { get { activeTab.settings } set { activeTab.settings = newValue } }
    var formatSummaries = [NSTextField]()
    var formatMetrics: PageMetrics? { get { activeTab.formatMetrics } set { activeTab.formatMetrics = newValue } }
    var preEditor: NSTextView?
    var currentURL: URL? { get { activeTab.currentURL } set { activeTab.currentURL = newValue } }
    var initial: MuXDocument { get { activeTab.initial } set { activeTab.initial = newValue } }
    var isExample: Bool { get { activeTab.isExample } set { activeTab.isExample = newValue } }
    var updated: Bool { get { activeTab.updated } set { activeTab.updated = newValue } }
    var sideVisible = true
    var modalColorBG = false
    var revision = 0
    var compileCache: CompileCache { get { activeTab.compileCache } set { activeTab.compileCache = newValue } }
    var compileTicket: CompileTicket?
    let help = label("", 12, .regular, muted)
    weak var fillButton: Tool?
    var listButtons = [Tool]()
    var modeTool: Tool!
    var contextKey = ""
    var toolTab = 0
    var toolbarBox: Int?
    var recordedStyle: Style?
    var activeDocumentKey: [String] = []
    var manual: Bool { get { activeTab.manual } set { activeTab.manual = newValue } }
    var fillMode = false
    var message: String { get { activeTab.message } set { activeTab.message = newValue } }
    var ready: Bool { get { activeTab.ready } set { activeTab.ready = newValue } }
    var pending: DispatchWorkItem?
    let queue = DispatchQueue(label: "mux.engine", qos: .userInitiated)
    var visibleObserver: NSObjectProtocol?
    let inserts = Panel(ink("F7F5FB"))
    let contextTools = Panel(ink("F7F5FB"))
    var testing = false
    var current: MuXDocument { MuXDocument.capture(paper.attributedString(), settings) }
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppFonts.register()
        NSApp.appearance = NSAppearance(named: .aqua)
        installMenu()
        DispatchQueue.global(qos: .utility).async { _ = MacTeX.packages }
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        window = NSWindow(
            contentRect: NSRect(
                x: 0, y: 0, width: min(1250, screen.width - 40), height: min(900, screen.height - 48)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered,
            defer: false)
        window.tabbingMode = .disallowed
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.title = "MuX"
        window.delegate = self
        window.minSize = NSSize(width: 920, height: 590)
        window.isReleasedWhenClosed = false
        window.contentView = root
        window.center()
        root.addSubview(header)
        root.addSubview(bar)
        root.addSubview(footer)
        root.addSubview(side)
        root.addSubview(scroll)
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        documents = [activeTab]
        configurePaper()
        visibleObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
        ) { [weak self] _ in self?.pageCount() }
        buildTools()
        root.addSubview(inserts)
        buildInsertBar()
        root.onResize = { [weak self] in self?.arrange() }
        arrange()
        load(MuXDocument(), url: nil)
        if testing {
            window.orderBack(nil)
        } else {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        window.makeFirstResponder(paper)
        #if MUX_TESTS
        releaseCheck()
        #endif
    }
    func configurePaper() {
        scroll.documentView = paper
        paper.setup()
        paper.objectMenu = { [weak self] in self?.objectActions() }
        paper.openBand = { [weak self] in self?.editBand(page: $0, footer: $1, at: $2) }
        paper.openCommand = { [weak self] range in self?.commandDialog(range) }
        paper.openObjectCommand = { [weak self] action, range in self?.editObjectCommand(action, at:range) }
        paper.openInlineCommand = { [weak self] action, range in self?.editInlineCommand(action, at:range) }
        paper.openBoxCommand = { [weak self] pair in self?.editBoxCommand(pair) }
        paper.registerForDraggedTypes(paper.registeredDraggedTypes + [.fileURL])
        paper.openDocuments = { [weak self] in self?.enqueueOpen($0) }
        paper.projectFolder = { [weak self] in (self?.importURL ?? self?.currentURL)?.deletingLastPathComponent() }
        paper.changed = { [weak self, weak paper] in if self?.paper === paper { self?.schedule() } }
        paper.selectionChanged = { [weak self, weak paper] in if self?.paper === paper { self?.syncTools() } }
        paper.editCaption = { [weak self] in self?.captionDialog() }
    }
    func arrange() {
        guard !documents.isEmpty else { return }
        let w = root.bounds.width
        let h = root.bounds.height
        let sw: CGFloat = sideVisible ? 268 : 0
        guard w > 500 else { return }
        header.frame = NSRect(x: 0, y: 0, width: w, height: 51)
        arrangeTitle()
        inserts.put(agentButton,w - 151,4,99,30)
        agentButton.selected = false
        inserts.put(sideButton, w - 47, 4, 34, 30)
        footer.put(status, w - 470, 8, 171, 19)
        footer.put(statusButton, w - 473, 2, 181, 28)
        footer.put(modeTool, w - 288, 2, 103, 28)
        help.frame.size.width = max(0, w - 796)
        bar.frame = NSRect(x: 0, y: 51, width: w, height: 47)
        footer.frame = NSRect(x: 0, y: h - 33, width: w, height: 33)
        footer.put(zoomOut, w - 172, 2, 29, 28)
        footer.put(zoomLabel, w - 143, 9, 52, 17)
        footer.put(zoomIn, w - 91, 2, 29, 28)
        footer.put(fit, w - 50, 2, 34, 28)
        inserts.frame = NSRect(x: 0, y: 98, width: w, height: 39)
        side.isHidden = !sideVisible
        side.frame = NSRect(x: w - sw, y: 137, width: sw, height: h - 170)
        sidebar.frame = NSRect(x: 1, y: 86, width: 267, height: h - 256)
        scroll.frame = NSRect(x: 0, y: 137, width: w - sw, height: h - 170)
        paper.reframe()
    }
    func buildTools() {
        title.lineBreakMode = .byTruncatingMiddle
        pathLabel.lineBreakMode = .byTruncatingMiddle
        sideButton = Tool("sidebar.right", "문서 설정 보기 / 가리기") { self.toggleSide() }
        sideButton.selected = true
        statusButton = Tool("", "조판 상태 자세히 보기") { self.report() }
        modeTool = Tool("bolt.horizontal", "자동 조판 또는 수동 조판", "자동 조판") { self.modeMenu() }
        modeTool.selected = true
        status.alignment = .right
        for y: CGFloat in [0, 46] { bar.put(Panel(edge), 0, y, 5000, 1) }
        var x: CGFloat = 14
        func divide() {
            x += 4
            bar.put(Panel(edge), x, 13, 1, 21)
            x += 6
        }
        @discardableResult func add(_ icon: String, _ hint: String, _ action: @escaping () -> Void) -> Tool {
            defer { x += 32 }
            return bar.put(Tool(icon, hint, action: action), x, 8, 31, 31)
        }
        func fontPicker(_ picker: NSPopUpButton, _ korean: Bool, _ width: CGFloat) {
            let labelText = korean ? "한글" : "영문"
            bar.put(label(labelText, 11.5, .semibold, muted), x, 15, 28, 18)
            x += 29
            picker.target = self
            picker.action = korean ? #selector(setKoreanFont) : #selector(setFont)
            picker.font = .systemFont(ofSize: 12)
            picker.setAccessibilityLabel(labelText + " 글꼴")
            let names = korean ? koreanFonts.map(\.name) : fonts
            picker.addItems(withTitles: names + ["클래스 기본값"])
            for (i, name) in names.enumerated() {
                var s = Style()
                if korean { s.koreanFace = koreanFonts[i].id } else { s.fixFace(i) }
                let family = Typeface(s, korean: korean)
                let font = family.previewFont(size: 14)
                let sample = NSMutableAttributedString(string: korean ? "가  " : "Aa  ", attributes: [.font: font])
                sample.append(NSAttributedString(string: name, attributes: [.font: NSFont.systemFont(ofSize: 12)]))
                picker.item(at: i)?.attributedTitle = sample
                picker.item(at: i)?.toolTip = name
                let available = family.bundled.map { AppFonts.url($0.filename(false, false)) != nil }
                    ?? (family.face < 8 || NSFont(name: family.name, size: 12) != nil)
                if !available {
                    picker.menu?.autoenablesItems = false
                    picker.item(at: i)?.isEnabled = false
                }
            }
            bar.put(picker, x, 10, width, 26)
            x += width + 6
        }
        fontPicker(koreanPicker, true, 124)
        fontPicker(face, false, 151)
        size.addItems(
            withObjectValues: [
                8, 9, 10, 11, 12, 13, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 36, 42, 48, 60, 72, 96,
            ].map(String.init))
        size.insertItem(withObjectValue: "자동", at: 0)
        size.target = self
        size.action = #selector(setSize)
        size.delegate = self
        size.toolTip = "글자 크기 (6–96 pt)"
        size.completes = false
        bar.put(size, x, 12, 62, 24)
        x += 64
        divide()
        for (i, n) in ["bold", "italic", "underline", "strikethrough"].enumerated() {
            styles.append(add(n, ["굵게  ⌘B", "기울임  ⌘I", "밑줄  ⌘U", "취소선"][i]) { self.toggle(i) })
        }
        let code = bar.put(Tool("", "고정폭 글꼴  \\texttt  ⇧⌘M", "TT") { self.toggle(4) },x,8,31,31)
        x += 32
        code.font = NSFont.monospacedSystemFont(ofSize:14,weight:.semibold)
        code.identifier = NSUserInterfaceItemIdentifier("TextTT")
        code.update()
        styles.append(code)
        divide()
        color = add("textformat", "글자 색상") { self.palette(false) }
        bg = add("highlighter", "글자 배경색") { self.palette(true) }
        divide()
        for (i, n) in ["text.alignleft", "text.aligncenter", "text.alignright", "text.justify"].enumerated() {
            alignment.append(add(n, aligns[i]) { self.alignParagraph(i) })
        }
        divide()
        listButtons.append(add("list.bullet", "글머리 기호  ⇧⌘8") { self.bullets() })
        listButtons.append(add("list.number", "번호 매기기  ⇧⌘7") { self.numbers() })
        divide()
        add("eraser", "서식 지우기 · 클래스 기본값으로 복귀") {
            let base: Style =
                self.paper.cellInput?.captionIndex.map { .caption($0 >= 0) }
                ?? (self.paper.object?.grid == nil ? .body : Style(size: 10))
            self.apply { s in
                var clean = base
                clean.align = s.align
                clean.captionAlignment = s.captionAlignment
                clean.list = s.list
                clean.frames = s.frames
                clean.frameEdit = s.frameEdit
                s = clean
            }
        }
        side.put(Panel(edge), 0, 0, 1, 6000)
        side.put(label("문서 설정", 15, .semibold), 19, 17, 150, 22)
        side.put(Tool("xmark", "설정 닫기") { self.toggleSide() }, 225, 12, 29, 29)
        let preamble = side.put(Tool("chevron.left.forwardslash.chevron.right", "현재 문서의 Preamble 수정", "Preamble 수정") { [weak self] in
            self?.expandEditor()
        }, 17, 45, 232, 32)
        preamble.layer?.borderColor = edge.cgColor
        preamble.layer?.borderWidth = 1
        preamble.identifier = NSUserInterfaceItemIdentifier("EditPreamble")
        side.addSubview(sidebar)
        sidebar.hasVerticalScroller = true
        sidebar.autohidesScrollers = true
        sidebar.documentView = content
        footer.put(Panel(edge), 0, 0, 5000, 1)
        footer.put(count, 17, 9, 350, 18)
        footer.put(help, 310, 9, 405, 18)
        zoomLabel.alignment = .center
        zoomOut = Tool("minus", "축소") { self.setZoom(self.paper.zoom - 0.1) }
        zoomIn = Tool("plus", "확대") { self.setZoom(self.paper.zoom + 0.1) }
        fit = Tool("arrow.left.and.right", "너비에 맞춤") {
            self.setZoom((self.scroll.contentSize.width - 60) / (self.paper.layoutPDF?.sizes.first?.width ?? 595))
        }
    }
    @objc func toggleSide() {
        sideVisible.toggle()
        sideButton.selected = sideVisible
        arrange()
    }
    func setZoom(_ value: CGFloat) {
        paper.finishCell()
        let y = scroll.contentView.bounds.origin.y / paper.zoom
        paper.zoom = max(0.5, min(3, value))
        zoomLabel.stringValue = "\(Int(round(paper.zoom*100)))%"
        paper.reframe()
        scroll.contentView.scroll(
            to: NSPoint(x: max(0, (paper.frame.width - scroll.contentSize.width) / 2), y: y * paper.zoom))
    }
    func pageCount() {
        let y = scroll.contentView.bounds.midY
        let p = paper.pages.firstIndex(where: { $0.maxY >= y }) ?? max(0, paper.pages.count - 1)
        count.stringValue =
            "\(p+1) / \(max(1,paper.pages.count)) 페이지     ·     \(paper.string.count)자     ·     \(settings.cls).cls"
    }
    func syncTools() {
        syncObjects()
        guard color != nil else { return }
        var s = paper.active
        if let (index,_,_) = paper.selectedEmphasis {
            let keys: [WritableKeyPath<Style, Bool>] = [\.bold, \.italic, \.under, \.strike]
            if index == 4 { s.setCode(true) } else { s[keyPath:keys[index]] = true }
        }
        if let name = paper.alignmentEnvironment?.latex?.name {
            s.align = name == "center" ? 1 : name == "flushright" ? 2 : 0
        }
        if listButtons.count == 2 {
            let kind = paper.listKind
            listButtons[0].selected = kind == "itemize"
            listButtons[1].selected = kind == "enumerate"
        }
        let displaySize = s.autoSize ? "자동" : String(s.size)
        size.toolTip = s.autoSize ? "클래스에서 상속 · " + (s.relativeSize ?? "normalsize") : "글자 크기 (6–96 pt)"
        let index = s.autoFace ? fonts.count : s.face
        let ko =
            s.koreanFace.flatMap { id in koreanFonts.firstIndex { $0.id == id } }
            ?? (inheritsHangul ? koreanFonts.count : 0)
        if s == recordedStyle && koreanPicker.indexOfSelectedItem == ko && size.currentEditor() == nil
            && size.stringValue == displaySize
            && face.indexOfSelectedItem == index
        {
            return
        }
        recordedStyle = s
        face.selectItem(at: index)
        koreanPicker.selectItem(at: ko)
        koreanPicker.toolTip = "한글 글꼴 · " + (ko == koreanFonts.count ? "클래스 기본값" : koreanFonts[ko].name)
        face.toolTip = "영문 글꼴 · " + (s.autoFace ? "클래스 기본값" : fonts[index])
        if size.currentEditor() == nil { size.stringValue = displaySize }
        for (i, b) in styles.enumerated() { b.selected = [s.bold, s.italic, s.under, s.strike, s.isCode][i] }
        for (i, b) in alignment.enumerated() { b.selected = i == s.align }
        color.swatch(s.color)
        bg.swatch(s.bg)
    }
    func apply(_ para: Bool = false, _ edit: (inout Style) -> Void) {
        guard paper.commandInput?.finish(true) != false else { return }
        window.makeFirstResponder(paper.cellInput ?? paper)
        paper.format(paragraph: para, edit)
        syncTools()
    }
    @objc func setKoreanFont() {
        let i = koreanPicker.indexOfSelectedItem
        let id = koreanFonts.indices.contains(i) ? koreanFonts[i].id : nil
        apply { $0.koreanFace = id }
    }
    @objc func setFont() {
        let i = face.indexOfSelectedItem
        if i == fonts.count {
            apply { $0.inheritFace = true }
        } else if fonts.indices.contains(i) {
            apply { $0.fixFace(i) }
        } else {
            syncTools()
        }
    }
    func chooseSize(_ text: String) {
        if text == "자동" && (paper.object?.grid == nil || paper.cellInput?.captionIndex != nil) {
            apply {
                $0.inheritSize = true
                $0.relativeSize = nil
            }
        } else if let num = Int(text) {
            apply { $0.fixSize(min(96, max(6, num))) }
        } else {
            syncTools()
        }
    }
    @objc func setSize() { chooseSize(size.stringValue) }
    func comboBoxSelectionDidChange(_ notification: Notification) {
        let i = size.indexOfSelectedItem
        if i >= 0, let s = size.itemObjectValue(at: i) as? String {
            DispatchQueue.main.async { self.chooseSize(s) }
        }
    }
    func toggle(_ n: Int) {
        if let (index,t,body) = paper.selectedEmphasis, n == index, let storage = paper.textStorage {
            let text = storage.attributedSubstring(from:body)
            paper.replaceBoxText(t.range,text,selection:NSRange(location:t.start,length:text.length),name:"서식 해제")
            syncTools()
            return
        }
        if n == 4 {
            let on = !paper.active.isCode
            apply { $0.setCode(on) }
            return
        }
        let keys: [WritableKeyPath<Style, Bool>] = [\.bold, \.italic, \.under, \.strike]
        let key = keys[n]
        let on = !paper.active[keyPath: key]
        apply { $0[keyPath: key] = on }
    }
    @objc func chooseStyle(_ item: NSMenuItem) { toggle(item.tag) }
    func palette(_ background: Bool, cell: Bool = false) {
        let menu = paletteMenu(background, cell: cell)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: cell ? fillButton : (background ? bg : color))
    }
    func paletteMenu(_ background: Bool, cell: Bool) -> NSMenu {
        fillMode = cell
        modalColorBG = background
        let menu = NSMenu()
        let choices =
            background
            ? [
                ("배경색 없음", ""), ("레몬", "FFF0A6"), ("살구", "FFDABD"), ("연분홍", "FCD5E3"), ("민트", "BDEEDC"),
                ("하늘", "C9E7FF"), ("라벤더", "DFDAFF"), ("은회색", "E3E8EB"),
            ]
            : [
                ("먹색", "22262D"), ("검정", "000000"), ("회색", "65727D"), ("빨강", "C23439"), ("주황", "C3571A"),
                ("초록", "15864B"), ("청록", "10796E"), ("파랑", "205FCC"), ("보라", "7443BC"), ("흰색", "FFFFFF"),
            ]
        let more =
            cell
            ? [
                ("청록", "13645B"), ("남색", "274260"), ("파랑", "2062AA"), ("자주", "773F60"), ("검정", "000000"),
                ("흰색", "FFFFFF"),
            ] : []
        if !background && !cell && (paper.object?.grid == nil || paper.cellInput?.captionIndex != nil) {
            menu.addItem(withTitle: "클래스 기본색", action: #selector(defaultColor), keyEquivalent: "").target = self
        }
        for (name, hex) in choices + more {
            let item = NSMenuItem(title: name, action: #selector(pickColor(_:)), keyEquivalent: "")
            item.representedObject = hex
            item.target = self
            if !hex.isEmpty {
                item.image = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { rect in
                    ink(hex).setFill()
                    NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3).fill()
                    return true
                }
            }
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "사용자 색상…", action: #selector(customColor), keyEquivalent: "").target = self
        return menu
    }
    @objc func defaultColor() { apply { $0.inheritColor = true } }
    @objc func pickColor(_ item: NSMenuItem) {
        if let hex = item.representedObject as? String {
            if fillMode {
                setFill(hex)
                return
            }
            apply { if self.modalColorBG { $0.bg = hex } else { $0.fixColor(hex) } }
        }
    }
    @objc func customColor() {
        let picker = NSColorPanel.shared
        picker.color = ink(
            modalColorBG ? (paper.active.bg.isEmpty ? "FFF0A6" : paper.active.bg) : paper.active.color)
        picker.showsAlpha = false
        picker.isContinuous = false
        picker.setTarget(self)
        picker.setAction(#selector(panelColor(_:)))
        picker.orderFront(nil)
    }
    @objc func panelColor(_ p: NSColorPanel) {
        let hex = p.color.hex
        if fillMode {
            setFill(hex)
            return
        }
        paper.format { if self.modalColorBG { $0.bg = hex } else { $0.fixColor(hex) } }
    }
    func setFill(_ hex: String) {
        let span = paper.selectedSpan
        paper.cellInput?.backgroundColor = ink(hex.isEmpty ? "FFFFFF" : hex)
        paper.changeGrid { $0.update(span) { $0.fill = hex } }
    }
    func modeMenu() {
        let m = NSMenu()
        for (i, title) in ["자동 조판", "수동 조판", "지금 조판    ⌘↩"].enumerated() {
            let item = m.addItem(withTitle: title, action: #selector(selectMode(_:)), keyEquivalent: "")
            item.tag = i
            item.target = self
            if (i == 0 && !manual) || (i == 1 && manual) { item.state = .on }
        }
        m.popUp(positioning: nil, at: .zero, in: modeTool)
    }
    @objc func selectMode(_ item: NSMenuItem) {
        if item.tag == 2 {
            rebuild()
            return
        }
        manual = item.tag == 1
        modeTool.title = manual ? "수동 조판" : "자동 조판"
        modeTool.selected = !manual
        if !manual && !ready { schedule(force: true) }
    }
}
