import AppKit

extension Paper {
    func adjacentFigure(_ k: Int) -> Int? {
        guard k + 1 < tokens.count else { return nil }
        for i in (k + 1)..<tokens.count {
            if let block = tokens[i].block { return block.photos.isEmpty ? nil : i }
            if !tokens[i].space && !tokens[i].newline { break }
        }
        return nil
    }
    func joinNext() {
        guard let k = selectedObject, let first = object, let j = adjacentFigure(k), let second = tokens[j].block,
            first.photos.count + second.photos.count <= 6
        else { return }
        guard let group = Block.grouping([first, second]) else { return }
        let r = NSRange(location: tokens[k].start, length: tokens[j].end - tokens[k].start)
        replaceBlock(group, at: r)
    }
    func separatePhoto() {
        guard var b = object, b.photos.count >= 2, b.photos.indices.contains(photoIndex), let store = textStorage
        else { return }
        let r = selectedRange()
        let p = b.photos.remove(at: photoIndex)
        let new = p.standalone(b.floatSpec)
        b.collapseLastPart()
        let s = NSMutableAttributedString(attributedString: b.string)
        s.append(NSAttributedString(string: "\n", attributes: Style().attrs))
        s.append(new.string)
        breakUndoCoalescing()
        guard shouldChangeText(in: r, replacementString: s.string) else { return }
        photoIndex = 0
        store.replaceCharacters(in: r, with: s)
        anchor = r.location + 2
        setSelectedRange(NSRange(location: anchor, length: 1))
        typingAttributes = Style().attrs
        didChangeText()
        selection()
    }
}
extension Editor {
    @objc func groupAction(_ item: NSMenuItem) {
        guard let k = paper.selectedObject, let b = paper.object else { return }
        switch item.tag {
        case 0: importPictures(group: true)
        case 1:
            guard let j = paper.adjacentFigure(k), let other = paper.tokens[j].block else { return }
            if b.photos.count + other.photos.count > 6 {
                showError(Problem("한 그룹에 최대 여섯 장을 넣을 수 있습니다."))
                return
            }
            paper.joinNext()
        case 2, 3:
            let old = paper.photoIndex
            let new = old + (item.tag == 2 ? -1 : 1)
            guard b.photos.indices.contains(new) else { return }
            paper.photoIndex = new
            paper.changeBlock { $0.photos.swapAt(old, new) }
        case 4: paper.separatePhoto()
        default: break
        }
    }
}
