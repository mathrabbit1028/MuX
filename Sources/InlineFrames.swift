import Foundation

// A table or caption stores rich text in runs. The group identity keeps two
// touching boxes separate, even if their contents use exactly the same face.
struct InlineFrame: Codable, Hashable {
    let id: UUID
    let prefix: String
    init(_ prefix: String) {
        self.prefix = prefix
        id = UUID()
    }
    var valid: Bool {
        guard prefix.utf8.count <= 2048, prefix.hasSuffix("{") else { return false }
        var r = TeXReader(prefix + "}")
        let name = r.command()
        return EditableText.frames.contains(name) && r.boxBody(name)?.body == "" && r.done
    }
}
struct FrameWriter {
    private var stack = [InlineFrame]()
    mutating func transition(_ frames: [InlineFrame]?) -> String {
        let next = frames ?? []
        var n = 0
        while n < min(stack.count, next.count) && stack[n] == next[n] { n += 1 }
        var out = String(repeating: "}}", count: stack.count - n)
        for frame in next.dropFirst(n) { out += "\\MuXInlineFrame{" + frame.prefix }
        stack = next
        return out
    }
}
