import AppKit

// Only included in the isolated check build.
extension Editor {
    func check(_ v: Bool, _ label: String) {
        if !v {
            print("FAIL", label, status.stringValue, message)
            fflush(stdout)
            exit(1)
        }
        print("PASS", label)
        fflush(stdout)
    }
    func afterRender(_ count: Int = 0, _ block: @escaping () -> Void) {
        if ready {
            block()
            return
        }
        if count > 150 || !message.isEmpty {
            check(false, "render")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.afterRender(count + 1, block) }
    }
    func captureUI(_ name: String) {
        root.layoutSubtreeIfNeeded()
        if let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
            root.cacheDisplay(in: root.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: name + ".png"))
        }
    }
}
