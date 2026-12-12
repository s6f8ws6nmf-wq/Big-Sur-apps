import Cocoa

// Plain AppKit entry point (no storyboard / nib), deployment target macOS 11.0 Big Sur.
let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
app.setActivationPolicy(.regular)
app.run()
