import AppKit
import SwiftUI

// Renders the attachment picker offscreen so its frost assets and typography can be inspected.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Type.load()

let size = NSSize(width: 640, height: 418)
let view = DirectorySheet(initial: NSHomeDirectory(), mode: .files, cancel: {}, apply: { _ in })
let host = NSHostingView(rootView: view.preferredColorScheme(.dark))
host.frame = NSRect(origin: .zero, size: size)
let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
window.contentView = host
window.orderFront(nil)
host.layoutSubtreeIfNeeded()

let output = CommandLine.arguments.dropFirst().first ?? "/tmp/picker.png"
DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
    host.layoutSubtreeIfNeeded()
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { exit(2) }
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output))
    print("wrote \(output)")
    exit(0)
}
app.run()
