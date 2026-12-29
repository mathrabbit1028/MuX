import AppKit
import UniformTypeIdentifiers

struct BibEntry {
    var key: String, title: String, author: String, year: String
    var summary: String { [key, author, year, title].joined(separator: " ") }
}
struct Bibliography: Codable, Equatable {
    var id = UUID()
    var source: String
    var name: String
    var style = "unsrt"
    static let styles = ["unsrt", "plain", "abbrv", "alpha"]
    var entries: [BibEntry] {
        let regex = try! NSRegularExpression(pattern: #"(?im)^\s*@([a-z]+)\s*[\{\(]\s*([^\s,{}()]+)\s*,"#)
        let full = source as NSString
        let matches = regex.matches(in: source, range: NSRange(location: 0, length: full.length))
        let fields = try! NSRegularExpression(
            pattern: #"(?i)\b(title|author|year)\s*=\s*(\{(?:[^{}]|\{[^{}]*\})*\}|"[^"]*"|\d+)"#)
        var result = [BibEntry]()
        for (i, m) in matches.enumerated() {
            let kind = full.substring(with: m.range(at: 1)).lowercased()
            let key = full.substring(with: m.range(at: 2))
            if ["comment", "preamble", "string"].contains(kind)
                || key.range(of: "^[A-Za-z0-9:._+/-]+$", options: .regularExpression) == nil
            {
                continue
            }
            let end = i + 1 < matches.count ? matches[i + 1].range.location : full.length
            var dict = [String: String]()
            for part in fields.matches(
                in: source, range: NSRange(location: m.range.location, length: end - m.range.location))
            {
                dict[full.substring(with: part.range(at: 1)).lowercased()] = full.substring(with: part.range(at: 2))
                    .replacingOccurrences(of: #"[{}"]"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: "\n", with: " ")
            }
            result.append(
                BibEntry(
                    key: key, title: dict["title"] ?? key, author: dict["author"] ?? "", year: dict["year"] ?? ""))
        }
        return result
    }
}
extension TeX {
    // CurVe's publication list uses biblatex and usually \nocite{*}.
    // Keep the database in the document, separate from the saved class.
    var curveDatabase: String? {
        guard settings.cls == "curve", let bib = settings.bibliography,
            Preamble.valid(bib.name), !bib.name.contains("/"), bib.name.hasSuffix(".bib"),
            settings.classProfile.source.contains("\\addbibresource{\(bib.name)}"),
            tokens.contains(where: { $0.latex?.name == "printbibliography" }) else { return nil }
        return bib.name
    }
    var usesBib: Bool {
        curveDatabase != nil || settings.bibliography != nil && tokens.contains { $0.isSource && $0.text.contains("\\cite") }
    }
    mutating func planBibliography(in directory: URL) {
        guard usesBib, let bib = settings.bibliography else { return }
        // Never overwrite a user's existing database when exporting a copy.
        func available(_ name: String) -> Bool {
            let file = directory.appendingPathComponent(name + ".bib")
            return !fm.fileExists(atPath: file.path) || (try? TeXImport.readText(file)) == bib.source
        }
        bibliographyBase = "references"
        if !available(bibliographyBase) {
            bibliographyBase += "-" + bib.id.uuidString
            if !available(bibliographyBase) { bibliographyBase = "references-" + UUID().uuidString }
        }
    }
    var bibliographySource: String {
        guard curveDatabase == nil, usesBib, let bib = settings.bibliography, Bibliography.styles.contains(bib.style) else { return "" }
        return "\n\\bibliographystyle{\(bib.style)}\n\\bibliography{\(bibliographyBase)}\n"
    }
}

final class CitePanel: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    let table = NSTableView(), search = NSSearchField(), picker = NSPopUpButton()
    var all = [BibEntry](), visible = [BibEntry]()
    weak var insertButton: NSButton?
    func tableViewSelectionDidChange(_ notification: Notification) {
        insertButton?.isEnabled = table.selectedRow >= 0
    }
    func numberOfRows(in tableView: NSTableView) -> Int { visible.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard visible.indices.contains(row) else { return nil }
        let e = visible[row]
        let item =
            column?.identifier.rawValue == "title"
            ? label(e.title, 13, .medium)
            : label([e.key, e.author, e.year].filter { !$0.isEmpty }.joined(separator: " · "), 12, .regular, muted)
        item.toolTip = e.summary
        return item
    }
    func controlTextDidChange(_ obj: Notification) {
        visible = all.filter {
            search.stringValue.isEmpty || $0.summary.localizedCaseInsensitiveContains(search.stringValue)
        }
        table.reloadData()
        insertButton?.isEnabled = !visible.isEmpty
        if !visible.isEmpty { table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
    }
    @objc func accept() { if table.selectedRow >= 0 { NSApp.stopModal(withCode: .alertFirstButtonReturn) } }
    func choose(_ bib: Bibliography) -> (Int, [String], String) {
        all = bib.entries
        visible = all
        let alert = NSAlert()
        alert.messageText = "문헌 인용"
        alert.informativeText =
            all.isEmpty
            ? "\(bib.name)에 인용할 문헌이 없습니다. ‘인용 자료 수정’에서 BibTeX 항목을 추가하세요."
            : "\(bib.name)  ·  \(all.count)개 항목     ⌘ 클릭으로 여러 항목을 선택할 수 있습니다."
        let view = Panel(.clear)
        view.frame = NSRect(x: 0, y: 0, width: 650, height: 320)
        view.put(search, 0, 0, 650, 26)
        search.placeholderString = "제목, 저자, 연도, 인용 키 검색"
        search.delegate = self
        let scroll = view.put(NSScrollView(), 0, 36, 650, 243)
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        for (id, title, width) in [("title", "제목", 350.0), ("info", "키 · 저자 · 연도", 272.0)] {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.title = title
            col.width = width
            table.addTableColumn(col)
        }
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 25
        table.allowsMultipleSelection = true
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(accept)
        scroll.documentView = table
        table.reloadData()
        insertButton?.isEnabled = !visible.isEmpty
        if !visible.isEmpty { table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
        view.put(label("참고문헌 형식", 12, .medium, muted), 0, 294, 96, 20)
        picker.addItems(withTitles: Bibliography.styles)
        picker.selectItem(withTitle: bib.style)
        view.put(picker, 98, 289, 145, 28)
        view.put(label("인용한 자료가 문서 끝에 자동으로 표시됩니다.", 12, .regular, muted), 300, 294, 345, 20)
        alert.accessoryView = view
        if all.isEmpty {
            search.isEnabled = false
            picker.isEnabled = false
            view.put(label("자료를 추가하면 여기에서 문헌을 선택할 수 있습니다.", 13, .regular, muted), 171, 152, 330, 23)
        }
        for s in ["인용 삽입", "취소", all.isEmpty ? "인용 자료 수정…" : "형식 적용"] { alert.addButton(withTitle: s) }
        insertButton = alert.buttons.first
        insertButton?.isEnabled = !all.isEmpty
        alert.window.initialFirstResponder = search
        let code = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return (
            code, table.selectedRowIndexes.compactMap { visible.indices.contains($0) ? visible[$0].key : nil },
            picker.titleOfSelectedItem ?? "unsrt"
        )
    }
}
extension Editor {
    // A project can acquire references.bib after a .mux file was saved.
    // Keep the document unchanged if the user cancels the picker.
    func projectBibliography() -> Bibliography {
        if let bib = settings.bibliography { return bib }
        var bib = Bibliography(source: "", name: "references.bib")
        if let root = currentURL?.resolvingSymlinksInPath().deletingLastPathComponent() {
            let file = root.appendingPathComponent(bib.name).resolvingSymlinksInPath()
            if file.deletingLastPathComponent().path == root.path, let source = try? TeXImport.readText(file) {
                bib.source = source
            }
        }
        return bib
    }
    func installBib(_ bib: Bibliography) throws {
        let keys = bib.entries.map(\.key)
        guard !keys.isEmpty else { throw Problem("인용할 수 있는 BibTeX 항목이 없습니다. 항목은 새 줄의 @로 시작해야 합니다.") }
        guard keys.count == Set(keys).count else { throw Problem("같은 키를 사용하는 항목이 있습니다. 파일의 인용 키를 확인하세요.") }
        guard bib != settings.bibliography else { return }
        setBib(bib)
    }
    func setBib(_ value: Bibliography?) {
        let previous = settings.bibliography
        paper.undoManager?.separateDocumentAction()
        paper.undoManager?.registerUndo(withTarget: self) { $0.setBib(previous) }
        paper.undoManager?.setActionName("인용 자료 수정")
        settings.bibliography = value
        schedule()
    }
    @objc func editBibliography() {
        paper.finishCell()
        var bib = projectBibliography()
        let panel = NSAlert()
        panel.messageText = "인용 자료 수정"
        panel.informativeText =
            "\(bib.name) · 이 문서에 저장할 BibTeX 내용을 편집하거나 다른 .bib 파일을 선택하세요. 기존 인용 키를 바꾸면 본문의 인용도 수정해야 합니다."
        let (scroll, field) = codeEditor(bib.source, width: 600, height: 340)
        panel.accessoryView = scroll
        for label in ["적용", "취소", ".bib 파일 불러오기…"] { panel.addButton(withTitle: label) }
        panel.window.initialFirstResponder = field
        while true {
            switch panel.runModal() {
            case .alertFirstButtonReturn:
                bib.source = field.string
                do {
                    try installBib(bib)
                    return
                } catch { showError(error) }
            case .alertThirdButtonReturn:
                let files = NSOpenPanel()
                files.allowedContentTypes = [UTType(filenameExtension: "bib") ?? .data]
                if files.runModal() == .OK, let url = files.url {
                    do {
                        field.string = try TeXImport.readText(url)
                        bib.name = url.lastPathComponent
                        panel.informativeText = "\(bib.name) · 적용하면 문서에 저장된 인용 자료가 교체됩니다."
                    } catch { showError(error) }
                }
            default: return
            }
        }
    }
    @objc func cite() {
        paper.finishCell()
        let insertion = NSRange(location: NSMaxRange(paper.selectedRange()), length: 0)
        defer { window.makeFirstResponder(paper) }
        while true {
            var bib = projectBibliography()
            let chooser = CitePanel()
            let (result, keys, style) = chooser.choose(bib)
            if result == 2 && chooser.all.isEmpty {
                editBibliography()
                guard let updated = settings.bibliography, updated != bib else { return }
                continue
            }
            guard result == 2 || (result == 0 && !keys.isEmpty) else { return }
            bib.style = style
            do { try installBib(bib) } catch {
                showError(error)
                return
            }
            if result == 0 {
                window.makeFirstResponder(paper)
                paper.insertText("\\cite{" + keys.joined(separator: ",") + "}", replacementRange: insertion)
            }
            return
        }
    }
}
