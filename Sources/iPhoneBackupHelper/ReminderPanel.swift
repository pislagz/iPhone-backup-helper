import AppKit

/// The one-line message under the menu-bar icon. A borderless, non-activating panel: it never becomes key
/// and never activates the app, so it can't interrupt typing. Click: `onClick` (opens the device panel).
@MainActor
final class ReminderPanel {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private final class ClickView: NSVisualEffectView {
        var onClick: (() -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { onClick?() }
    }

    private let panel: Panel
    private let label = NSTextField(labelWithString: "")
    private let content = ClickView()
    var onClick: (() -> Void)?

    init() {
        panel = Panel(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 28),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        content.material = .popover
        content.state = .active
        content.blendingMode = .behindWindow
        content.wantsLayer = true
        content.layer?.cornerRadius = 8
        content.layer?.masksToBounds = true
        content.onClick = { [weak self] in self?.onClick?() }
        label.font = .systemFont(ofSize: NSFont.systemFontSize)
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        content.addSubview(label)
        panel.contentView = content
    }

    var isVisible: Bool { panel.isVisible }

    /// Shows `text` under `anchor` (the status item's window frame, in screen coordinates).
    func show(text: String, below anchor: NSRect, on screen: NSScreen?) {
        label.stringValue = text
        label.sizeToFit()
        let screenFrame = (screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let maxWidth = max(200, screenFrame.width - 24)
        let width = min(label.frame.width, maxWidth - 28) + 28
        let height: CGFloat = 28
        label.frame = NSRect(x: 14, y: (height - label.frame.height) / 2, width: width - 28, height: label.frame.height)
        var x = anchor.midX - width / 2
        if screenFrame != .zero { x = min(max(x, screenFrame.minX + 6), screenFrame.maxX - width - 6) }
        let frame = NSRect(x: x, y: anchor.minY - height - 4, width: width, height: height)
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless() // no activation, no key window
    }

    func hide() {
        panel.orderOut(nil)
    }
}
