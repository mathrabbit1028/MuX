import AppKit

// Handle Command-F even during a modal run loop. Leave Control-F
// available for the standard macOS cursor movement binding.
final class MuXApplication: NSApplication {
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let editor = delegate as? Editor, editor.routeShortcut(event) { return }
        super.sendEvent(event)
    }
}

extension Editor {
    func routeShortcut(_ e: NSEvent) -> Bool {
        guard [3, 5, 13, 36, 48, 53, 76].contains(e.keyCode) else { return false }
        let flags = e.modifierFlags.intersection([.control, .command, .option, .shift])
        if e.keyCode == 48, flags == .control || flags == [.control, .shift],
            NSApp.modalWindow == nil, window.attachedSheet == nil, e.window === window
        {
            cycleTab(flags.contains(.shift) ? -1 : 1)
            return true
        }
        if finder.panel.isVisible && (finder.panel.isKeyWindow || e.window === finder.panel)
            && (e.keyCode == 53 || e.keyCode == 36 || e.keyCode == 76)
        {
            if (finder.panel.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
            if e.keyCode == 53 { finder.dismiss() } else { finder.step(flags.contains(.shift) ? -1 : 1) }
            return true
        }
        let base = flags.subtracting(.shift)
        guard base == .command else { return false }
        if e.keyCode == 13 && flags == .command && finder.panel.isKeyWindow {
            finder.dismiss()
            return true
        }
        if e.keyCode == 3 && !flags.contains(.shift) {
            findInWindow(e.window)
            return true
        }
        if e.keyCode == 5 && finder.panel.isVisible {
            finder.step(flags.contains(.shift) ? -1 : 1)
            return true
        }
        return false
    }

    @objc func beginSearch() {
        findInWindow(nil)
    }
    func findInWindow(_ eventWindow: NSWindow?) {
        if finder.panel.isKeyWindow {
            finder.focus()
            return
        }
        guard let host = NSApp.modalWindow ?? eventWindow ?? NSApp.keyWindow ?? window else { return }
        if let text = host.firstResponder as? NSTextView {
            finder.open(text)
        } else if host === window && !documents.isEmpty {
            finder.open(paper.cellInput ?? paper)
        } else {
            func editable(in v: NSView) -> NSTextView? {
                if v.isHidden { return nil }
                if let text = v as? NSTextView, text.isEditable { return text }
                for child in v.subviews { if let found = editable(in: child) { return found } }
                return nil
            }
            if let root = host.contentView, let text = editable(in: root) { finder.open(text) }
        }
    }
}

struct FindHit {
    let range: NSRange
    var part: Int = -1
    var cell: Span?
    var inside: NSRange?
}

final class FindController: NSObject, NSSearchFieldDelegate, NSWindowDelegate {
    let panel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 390, height: 46),
        styleMask: [.titled, .fullSizeContentView, .utilityWindow], backing: .buffered, defer: false)
    let field = NSSearchField()
    let counter = label("", 12, .medium, muted)
    weak var target: NSTextView?
    private weak var owner: NSWindow?
    private var closing: NSObjectProtocol?
    private var start = 0
    private(set) var hits = [FindHit]()
    private(set) var index = -1
    private weak var resultField: CellInput?

    override init() {
        super.init()
        panel.isReleasedWhenClosed = false
        panel.title = "찾기"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.worksWhenModal = true
        panel.hidesOnDeactivate = true
        panel.delegate = self
        let bar = Panel()
        panel.contentView = bar
        field.placeholderString = "찾기"
        field.identifier = NSUserInterfaceItemIdentifier("FindText")
        field.delegate = self
        field.sendsSearchStringImmediately = true
        bar.put(field, 10, 9, 208, 28)
        counter.alignment = .center
        bar.put(counter, 220, 14, 68, 20)
        bar.put(Tool("chevron.up", "이전 결과  ⇧↩") { [weak self] in self?.step(-1) }, 289, 8, 30, 29)
        bar.put(Tool("chevron.down", "다음 결과  ↩") { [weak self] in self?.step(1) }, 320, 8, 30, 29)
        bar.put(Tool("xmark", "찾기 닫기  Esc") { [weak self] in self?.dismiss() }, 353, 8, 29, 29)
    }

    func open(_ view: NSTextView) {
        guard let window = view.window else { return }
        dismiss(restore: false)
        owner = window
        target = view
        let selection = view.selectedRange()
        start = selection.location
        if selection.length > 0 && selection.length <= 96 {
            let s = (view.string as NSString).substring(with: selection)
            if !s.contains(marker) && !s.contains("\n") { field.stringValue = s }
        }
        let screen = window.screen?.visibleFrame ?? window.frame
        let y = min(screen.maxY - 4, window.frame.maxY + (view is Paper ? -48 : 45))
        let x = max(screen.minX, min(screen.maxX - panel.frame.width, window.frame.maxX - panel.frame.width - 12))
        panel.setFrameTopLeftPoint(NSPoint(x: x, y: y))
        closing = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) {
            [weak self] _ in self?.dismiss(restore: false)
        }
        panel.makeKeyAndOrderFront(nil)
        focus()
        refresh()
    }

    func focus() {
        panel.makeFirstResponder(field)
        field.selectText(nil)
    }
    func windowDidResignKey(_ notification: Notification) {
        if panel.isVisible { dismiss(restore: false) }
    }
    func dismiss(restore: Bool = true) {
        guard owner != nil || panel.isVisible else { return }
        let old = owner
        let text = resultField ?? target
        owner = nil
        target = nil
        resultField = nil
        if let closing {
            NotificationCenter.default.removeObserver(closing)
            self.closing = nil
        }
        hits.removeAll()
        index = -1
        panel.orderOut(nil)
        if restore, let old, old.isVisible {
            old.makeKey()
            if let text, text.window === old { old.makeFirstResponder(text) }
        }
    }

    func controlTextDidChange(_ obj: Notification) { refresh() }
    func refresh() {
        hits.removeAll(keepingCapacity: true)
        index = -1
        guard let target, target.window === owner else {
            dismiss(restore: false)
            return
        }
        let needle = field.stringValue
        guard !needle.isEmpty else {
            counter.stringValue = ""
            return
        }
        func ranges(_ value: String, _ visit: (NSRange) -> Void) {
            let s = value as NSString
            var pos = 0
            while pos < s.length {
                let found = s.range(
                    of: needle, options: [.caseInsensitive, .widthInsensitive],
                    range: NSRange(location: pos, length: s.length - pos))
                if found.location == NSNotFound || found.length == 0 { break }
                visit(found)
                pos = NSMaxRange(found)
            }
        }
        ranges(target.string) { hits.append(FindHit(range: $0)) }
        if let p = target as? Paper {
            for token in p.tokens {
                guard let block = token.block else { continue }
                for part in -1..<block.photos.count {
                    let grid = part == -1 ? block.grid : block.photos[part].grid
                    if let grid {
                        for r in grid.values.indices {
                            for c in grid.widths.indices {
                                let span = grid.region(r, c)
                                if span.r != r || span.c != c { continue }
                                ranges(grid.contents(span)) {
                                    hits.append(FindHit(range: token.range, part: part, cell: span, inside: $0))
                                }
                            }
                        }
                    }
                    ranges(part < 0 ? block.caption : block.photos[part].caption) {
                        hits.append(FindHit(range: token.range, part: part, inside: $0))
                    }
                }
            }
            hits.sort { $0.range.location < $1.range.location }
        }
        if hits.isEmpty {
            counter.stringValue = "결과 없음"
            return
        }
        index = hits.firstIndex(where: { $0.range.location >= start }) ?? 0
        reveal()
    }
    func step(_ offset: Int) {
        if hits.isEmpty {
            refresh()
            return
        }
        index = (index + offset + hits.count) % hits.count
        reveal()
    }
    func reveal() {
        guard let target, target.window === owner, hits.indices.contains(index) else { return }
        let hit = hits[index]
        counter.stringValue = "\(index+1) / \(hits.count)"
        if let p = target as? Paper {
            if let last = resultField {
                last.done(false)
                resultField = nil
            }
            p.photoIndex = max(0, hit.part)
            p.selectedSpan = hit.cell ?? Span(0, 0)
            var selection = hit.range
            // Highlight the complete atomic command. Replacing a fragment of
            // its visible argument would otherwise corrupt its delimiters.
            for i in p.commandIndices where NSIntersectionRange(p.tokens[i].range, hit.range).length > 0 {
                selection = NSUnionRange(selection, p.tokens[i].range)
            }
            p.selectCommand(selection)
            if let inner = hit.inside {
                if hit.cell == nil { p.startCaption(hit.part) } else { p.startCell() }
                if let input = p.cellInput, NSMaxRange(inner) <= input.string.utf16.count {
                    resultField = input
                    input.setSelectedRange(inner)
                    input.scrollRangeToVisible(inner)
                    input.scrollToVisible(input.bounds)
                }
            }
        } else if NSMaxRange(hit.range) <= target.string.utf16.count {
            target.setSelectedRange(hit.range)
            target.scrollRangeToVisible(hit.range)
            if target.isFieldEditor == false && !(target is CellInput) { target.showFindIndicator(for: hit.range) }
        }
    }
}
