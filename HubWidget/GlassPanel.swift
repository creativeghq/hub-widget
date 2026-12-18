import AppKit
import SwiftUI

/// The floating card under the menu-bar icon. It takes the keyboard without activating the app, so the
/// app you were typing in stays in front and Quick Fill can paste into it.
final class GlassPanel: NSPanel {
    static let size = NSSize(width: 384, height: 560)
    static let radius: CGFloat = 26
    var onClose: () -> Void = {}

    init<Content: View>(content: Content) {
        super.init(contentRect: NSRect(origin: .zero, size: Self.size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        animationBehavior = .utilityWindow
        let host = NSHostingView(rootView: content
            .frame(width: Self.size.width, height: Self.size.height)
            .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous)))
        host.sizingOptions = []
        contentView = Self.backdrop(around: host)
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onClose() }

    /// Centred under the icon and kept on its screen.
    func show(under button: NSView) {
        guard let window = button.window else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? anchor
        let x = min(max(anchor.midX - frame.width / 2, screen.minX + 8), screen.maxX - frame.width - 8)
        setFrameOrigin(NSPoint(x: x, y: anchor.minY - frame.height - 8))
        makeKeyAndOrderFront(nil)
        invalidateShadow()
    }

    /// macOS 26 draws its own Liquid Glass; earlier versions get the system's behind-window blur.
    private static func backdrop(around host: NSView) -> NSView {
        let frame = NSRect(origin: .zero, size: size)
        host.frame = frame
        host.autoresizingMask = [.width, .height]
        // Looked up by name: the release is built with an SDK that predates the class.
        if let type = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = type.init(frame: frame)
            if glass.responds(to: NSSelectorFromString("setCornerRadius:")), glass.responds(to: NSSelectorFromString("setContentView:")) {
                glass.setValue(radius, forKey: "cornerRadius")
                glass.setValue(host, forKey: "contentView")
                return glass
            }
        }
        let blur = NSVisualEffectView(frame: frame)
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.maskImage = mask
        blur.addSubview(host)
        return blur
    }

    private static var mask: NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}
