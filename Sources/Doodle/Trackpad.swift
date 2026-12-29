import AppKit

struct FingerTouch {
    var id: AnyHashable
    var position: CGPoint  // 0...1 across the trackpad, origin bottom left
    var pad: CGSize
}

/// Turns fingers on the trackpad into ink: the trackpad is the page and one finger is the pen.
/// Two fingers are left to the scroll view (scroll, pinch).
final class Trackpad {
    private(set) var active = false
    var aspect: CGFloat = 1.6
    var frame: () -> CGRect = { .zero }
    var onChange: () -> Void = {}

    private weak var canvas: CanvasView?
    private var pen: AnyHashable?
    private var penStart = 0.0
    private var waitingForLift = false
    private var pointerHome: CGPoint?

    init(canvas: CanvasView) {
        self.canvas = canvas
        canvas.onTouches = { [weak self] in self?.touches($0) }
    }

    /// Holds the pointer still over the page: touches go to the view under it, and it must not wander while drawing.
    func start(holdPointer: Bool = true) {
        guard !active, let canvas, let window = canvas.window else { return }
        active = true
        canvas.trackpadActive = true
        window.makeFirstResponder(canvas)
        if holdPointer {
            pointerHome = CGEvent(source: nil)?.location
            let f = window.convertToScreen(canvas.convert(frame(), to: nil))
            let top = NSScreen.screens[0].frame.maxY
            CGWarpMouseCursorPosition(CGPoint(x: f.midX, y: top - f.midY))
            CGAssociateMouseAndMouseCursorPosition(0)
            NSCursor.hide()
        }
        onChange()
    }

    func stop() {
        guard active else { return }
        active = false
        canvas?.end(.trackpad)
        canvas?.trackpadActive = false
        pen = nil
        waitingForLift = false
        if let home = pointerHome {
            CGWarpMouseCursorPosition(home)
            CGAssociateMouseAndMouseCursorPosition(1)
            NSCursor.unhide()
            pointerHome = nil
        }
        onChange()
    }

    func touches(_ fingers: [FingerTouch], at time: Double = ProcessInfo.processInfo.systemUptime) {
        guard active, let canvas else { return }
        if let pad = fingers.first?.pad, pad.height > 0, abs(aspect - pad.width / pad.height) > 0.01 {
            aspect = pad.width / pad.height
            onChange()
        }
        guard !fingers.isEmpty else {
            canvas.end(.trackpad)
            pen = nil
            waitingForLift = false
            return
        }
        if fingers.count > 1 {
            // A second finger means scroll or zoom. Drop the speck the first one left.
            if pen != nil { time - penStart < 0.15 ? canvas.cancel(.trackpad) : canvas.end(.trackpad) }
            pen = nil
            waitingForLift = true
            return
        }
        guard !waitingForLift else { return }
        let finger = fingers[0], f = frame()
        let p = CGPoint(x: f.minX + finger.position.x * f.width, y: f.minY + (1 - finger.position.y) * f.height)
        if pen == finger.id {
            canvas.extend(.trackpad, to: p)
        } else {
            canvas.begin(.trackpad, at: p)
            pen = finger.id
            penStart = time
        }
    }
}
