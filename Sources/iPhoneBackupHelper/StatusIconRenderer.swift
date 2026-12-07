import AppKit
import BackupCore

/// How "a backup is running" is shown in the bottom-right corner of the icon. Both are implemented so
/// pp can flip the constant (see docs/DECISIONS-FOR-PP.md).
enum BackingUpIndicator {
    /// A small dot that slowly blinks on/off (cheapest: two cached images, one tick every 0.8 s).
    case blinkingDot
    /// A small round loader that spins slowly (8 steps, 4 ticks per second).
    case spinner
}

enum StatusIconStyle {
    static let backingUpIndicator: BackingUpIndicator = .blinkingDot

    /// Seconds between two animation ticks (only runs while a backup is running).
    static var tickInterval: TimeInterval { backingUpIndicator == .blinkingDot ? 0.8 : 0.25 }
    /// Number of distinct frames of the animation.
    static var frames: Int { backingUpIndicator == .blinkingDot ? 2 : 8 }
}

/// Draws the menu-bar icon: a monochrome phone glyph plus a badge in the bottom-right corner. It is not a
/// template image (the badge must stay fully opaque while the phone is dimmed), so it is drawn for light
/// and dark menu bars separately; the caller passes the appearance of the status button.
enum StatusIconRenderer {
    private struct Key: Hashable {
        var kind: String
        var dark: Bool
        var frame: Int
    }

    private static var cache: [Key: NSImage] = [:]
    private static let size = NSSize(width: 20, height: 18)
    private static let dimmedAlpha: CGFloat = 0.45

    static func image(kind: MenuBarIconKind, dark: Bool, frame: Int) -> NSImage {
        let frame = kind == .backingUp ? frame % StatusIconStyle.frames : 0
        let key = Key(kind: String(describing: kind), dark: dark, frame: frame)
        if let cached = cache[key] { return cached }
        let image = NSImage(size: size, flipped: false) { rect in
            draw(kind: kind, color: dark ? .white : .black, frame: frame, in: rect)
            return true
        }
        image.isTemplate = false
        cache[key] = image
        return image
    }

    private static func draw(kind: MenuBarIconKind, color: NSColor, frame: Int, in rect: NSRect) {
        let dimmed: Bool
        switch kind {
        case .off, .passcode, .attention: dimmed = true
        default: dimmed = false
        }
        let phoneAlpha = kind == .off ? 0.4 : (dimmed ? dimmedAlpha : 1)
        if let phone = symbol("iphone.gen3", pointSize: 16, weight: .regular, color: color) {
            let origin = NSPoint(x: (rect.width - phone.size.width) / 2 - 1, y: (rect.height - phone.size.height) / 2)
            phone.draw(at: origin, from: .zero, operation: .sourceOver, fraction: phoneAlpha)
        }

        // Badge centre, bottom-right.
        let wide = kind == .doneAll
        let center = NSPoint(x: rect.maxX - (wide ? 6.5 : 5), y: 5)
        switch kind {
        case .plain, .off: return
        case .passcode:
            knockout(around: center, width: 9, height: 10)
            symbolCentered("lock.fill", pointSize: 7.5, weight: .bold, color: color, at: center)
        case .attention:
            knockout(around: center, width: 8, height: 10)
            symbolCentered("exclamationmark", pointSize: 8.5, weight: .heavy, color: color, at: center)
        case .backingUp:
            knockout(around: center, width: 9, height: 9)
            switch StatusIconStyle.backingUpIndicator {
            case .blinkingDot:
                if frame == 0 {
                    color.setFill()
                    NSBezierPath(ovalIn: NSRect(x: center.x - 2.5, y: center.y - 2.5, width: 5, height: 5)).fill()
                }
            case .spinner:
                drawSpinner(color: color, center: center, step: frame)
            }
        case .done:
            knockout(around: center, width: 9, height: 9)
            drawCheck(color: color, center: center)
        case .doneAll:
            knockout(around: center, width: 13, height: 9)
            drawCheck(color: color, center: NSPoint(x: center.x - 2.2, y: center.y))
            drawCheck(color: color, center: NSPoint(x: center.x + 2.2, y: center.y))
        }
    }

    /// Clears the phone behind the badge so the badge reads on the glyph.
    private static func knockout(around center: NSPoint, width: CGFloat, height: CGFloat) {
        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        context.compositingOperation = .destinationOut
        NSColor.black.setFill()
        let rect = NSRect(x: center.x - width / 2 - 0.5, y: center.y - height / 2 - 0.5, width: width + 1, height: height + 1)
        NSBezierPath(roundedRect: rect, xRadius: (height + 1) / 2, yRadius: (height + 1) / 2).fill()
        context.restoreGraphicsState()
    }

    private static func drawCheck(color: NSColor, center: NSPoint) {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: center.x - 2.8, y: center.y + 0.1))
        path.line(to: NSPoint(x: center.x - 0.9, y: center.y - 2.2))
        path.line(to: NSPoint(x: center.x + 2.8, y: center.y + 2.8))
        path.lineWidth = 1.5
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }

    private static func drawSpinner(color: NSColor, center: NSPoint, step: Int) {
        let radius: CGFloat = 3
        let ring = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        ring.lineWidth = 1.2
        color.withAlphaComponent(0.3).setStroke()
        ring.stroke()
        let start = 90 - CGFloat(step) * 45
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: radius, startAngle: start, endAngle: start - 100, clockwise: true)
        arc.lineWidth = 1.4
        arc.lineCapStyle = .round
        color.setStroke()
        arc.stroke()
    }

    private static func symbol(_ name: String, pointSize: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return nil }
        let tinted = NSImage(size: base.size, flipped: false) { rect in
            base.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        tinted.isTemplate = false
        return tinted
    }

    private static func symbolCentered(
        _ name: String, pointSize: CGFloat, weight: NSFont.Weight, color: NSColor, at center: NSPoint
    ) {
        guard let image = symbol(name, pointSize: pointSize, weight: weight, color: color) else { return }
        image.draw(
            at: NSPoint(x: center.x - image.size.width / 2, y: center.y - image.size.height / 2),
            from: .zero, operation: .sourceOver, fraction: 1)
    }
}
