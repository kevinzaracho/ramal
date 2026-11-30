import AppKit
import SwiftUI

/// Avisa cuál es la `NSWindow` que contiene la vista.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.onWindow = onWindow
    }

    final class ReaderView: NSView {
        var onWindow: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow?(window) }
        }
    }
}

/// Fondo con el material translúcido de macOS (el de las barras laterales, los popovers, etc.).
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blending: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .followsWindowActiveState
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        configure(view)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        configure(view)
    }

    private func configure(_ view: NSVisualEffectView) {
        view.material = material
        view.blendingMode = blending
        view.state = state
        view.maskImage = cornerRadius > 0 ? Self.mask(cornerRadius: cornerRadius) : nil
    }

    nonisolated static func mask(cornerRadius: CGFloat) -> NSImage {
        let edge = cornerRadius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius,
                                       bottom: cornerRadius, right: cornerRadius)
        image.resizingMode = .stretch
        return image
    }
}

/// Aplica "siempre encima" y "en todos los escritorios" a la ventana.
enum WindowPrefs {
    static func apply(to window: NSWindow?, alwaysOnTop: Bool, allSpaces: Bool) {
        guard let window else { return }
        window.level = alwaysOnTop ? .floating : .normal
        var behavior = window.collectionBehavior
        if allSpaces {
            behavior.insert(.canJoinAllSpaces)
            behavior.remove(.moveToActiveSpace)
        } else {
            behavior.remove(.canJoinAllSpaces)
        }
        window.collectionBehavior = behavior
    }
}
