import AppKit
import UniformTypeIdentifiers

extension Editor {
    var texType: UTType { UTType(filenameExtension: "tex") ?? UTType(importedAs: "org.tug.tex") }
    @objc func chooseTeX() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [texType]
        panel.prompt = "가져오기"
        panel.message = "여러 파일로 구성된 프로젝트는 메인 .tex 파일을 선택하세요."
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { enqueueOpen(panel.urls) }
    }
    func importTeX(_ url: URL, completion: @escaping () -> Void = {}) {
        let a = NSAlert()
        a.messageText = "‘\(url.lastPathComponent)’ 가져오기"
        a.informativeText =
            "신뢰할 수 있는 문서만 열어 주세요. XeLaTeX로 조판하며, 원본과 편집한 내용을 새 MuX 문서에 저장합니다. 일부 명령이나 배치는 달라질 수 있습니다."
        let files = NSButton(
            checkboxWithTitle: "연결된 .cls, .sty, 하위 문서, 그림, .bib와 폴더의 references.bib 함께 읽기", target: nil, action: nil
        )
        files.state = .on
        files.sizeToFit()
        a.accessoryView = files
        a.addButton(withTitle: "가져오기")
        a.addButton(withTitle: "취소")
        guard a.runModal() == .alertFirstButtonReturn else {
            completion()
            return
        }
        let resources = library
        let related = files.state == .on
        let wait = NSAlert()
        wait.messageText = "문서를 변환하는 중…"
        wait.informativeText = url.lastPathComponent
        let progress = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: 320, height: 16))
        progress.isIndeterminate = true
        progress.startAnimation(nil)
        wait.accessoryView = progress
        wait.addButton(withTitle: "취소")
        var outcome: Result<MuXDocument, Error>?
        wait.beginSheetModal(for: window) { _ in
            defer { completion() }
            guard let result = outcome else { return }
            do {
                var f = try result.get()
                guard try self.resolveMissing(&f) else { return }
                if let snapshot = f.settings.imported, !snapshot.notes.isEmpty {
                    let review = NSAlert()
                    review.messageText = "가져오기 전에 확인해 주세요"
                    review.informativeText =
                        snapshot.notes.prefix(6).map { "• " + $0 }.joined(separator: "\n")
                    review.addButton(withTitle: "계속")
                    review.addButton(withTitle: "취소")
                    guard review.runModal() == .alertFirstButtonReturn else { return }
                }
                self.addDocument(f, url: nil)
                self.importURL = url
                self.rememberFile(url)
                self.updateName()
                self.offerLibrary(importing: true)
            } catch { self.showError(error) }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try TeXImport(url, library: resources, allowFiles: related).read() }
            DispatchQueue.main.async {
                guard wait.window.sheetParent != nil else { return }
                outcome = result
                self.window.endSheet(wait.window)
            }
        }
    }
    func resolveMissing(_ f: inout MuXDocument) throws -> Bool {
        let prefix = "파일을 찾을 수 없습니다 · "
        var missing = (f.settings.imported?.notes ?? []).filter { $0.hasPrefix(prefix) }.map {
            String($0.dropFirst(prefix.count))
        }
        while !missing.isEmpty {
            let a = NSAlert()
            a.messageText = "클래스 또는 스타일 파일이 필요합니다"
            a.informativeText =
                missing.prefix(8).joined(separator: "\n")
                + "\n\n해당 파일이 있는 폴더를 선택하면 이 문서에 복사합니다. 신뢰할 수 있는 파일만 열어 주세요."
            a.addButton(withTitle: "폴더 선택…")
            a.addButton(withTitle: "취소")
            a.addButton(withTitle: "연결 없이 열기")
            let response = a.runModal()
            if response == .alertThirdButtonReturn { return true }
            guard response == .alertFirstButtonReturn else { return false }
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            guard panel.runModal() == .OK, let url = panel.url else { continue }
            var resolver = ProjectFiles(root: url, library: library)
            let next = try resolver.resolve(f.settings.classProfile)
            try f.settings.install(next)
            missing = resolver.missing
            f.settings.imported?.notes.removeAll { $0.hasPrefix(prefix) }
            f.settings.imported?.notes.append(contentsOf: missing.map { prefix + $0 })
        }
        return true
    }
}
