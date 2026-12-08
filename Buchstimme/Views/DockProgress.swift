import AppKit

/// Shows the progress of long tasks on the app's Dock icon.
@MainActor
enum DockProgress {
    private static var view: DockProgressView?

    static func show(_ fraction: Double?) {
        let tile = NSApp.dockTile
        guard let fraction else {
            if view != nil {
                tile.contentView = nil
                view = nil
                tile.display()
            }
            return
        }
        let current: DockProgressView
        if let view {
            current = view
        } else {
            current = DockProgressView(frame: NSRect(origin: .zero, size: tile.size))
            tile.contentView = current
            view = current
        }
        let value = min(1, max(0, fraction))
        guard abs(current.fraction - value) >= 0.005 || value == 0 else { return }
        current.fraction = value
        tile.display()
    }
}

private final class DockProgressView: NSView {
    var fraction = 0.0

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage?.draw(in: bounds)
        let track = NSRect(x: bounds.width * 0.12, y: bounds.height * 0.1, width: bounds.width * 0.76, height: bounds.height * 0.1)
        NSColor.black.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2).fill()
        var bar = track.insetBy(dx: 2.5, dy: 2.5)
        bar.size.width = max(bar.height, bar.width * fraction)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: bar, xRadius: bar.height / 2, yRadius: bar.height / 2).fill()
    }
}
