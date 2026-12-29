import AppKit

let app = MuXApplication.shared
let editor = Editor()
#if MUX_TESTS
editor.testing = true
#endif
app.setActivationPolicy(editor.testing ? .accessory : .regular)
app.delegate = editor
app.run()
