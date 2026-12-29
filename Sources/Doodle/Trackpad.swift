import AppKit

struct FingerTouch {
    var id: AnyHashable
    var position: CGPoint  // 0...1 across the trackpad, origin bottom left
    var pad: CGSize
}

/// Lies over the page while the trackpad draws, since the page itself is not told about single fingers.
final class TouchCatcher: NSView {
    var onTouches: ([FingerTouch]) -> Void = { _ in }
    weak var page: NSView?

    override init(frame: NSRect) {
        super.init(frame: frame)
        allowedTouchTypes = [.indirect]
        wantsRestingTouches = false
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }
    override func touchesBegan(with event: NSEvent) { forward(event) }
    override func touchesMoved(with event: NSEvent) { forward(event) }
    override func touchesEnded(with event: NSEvent) { forward(event) }
    override func touchesCancelled(with event: NSEvent) { onTouches([]) }
    override func scrollWheel(with event: NSEvent) { page?.scrollWheel(with: event) }
    override func magnify(with event: NSEvent) { page?.magnify(with: event) }
    override func mouseDown(with event: NSEvent) {}

    private func forward(_ event: NSEvent) {
        onTouches(event.touches(matching: .touching, in: self).filter { !$0.isResting }.map {
            FingerTouch(id: AnyHashable($0.identity as! NSObject), position: $0.normalizedPosition, pad: $0.deviceSize)
        })
    }
}

/// Turns fingers on the trackpad into the page's pointer: the trackpad is the page and one finger is the pen.
/// Two fingers are left to the page (scroll, pinch).
final class Trackpad {
    private(set) var active = false
    private(set) var aspect: CGFloat = 1.6
    var area: () -> CGRect = { .zero }  // in the window
    var point: (Page.Phase, CGPoint) -> Void = { _, _ in }
    var onChange: () -> Void = {}

    private var pen: AnyHashable?
    private var down = false
    private var at = CGPoint.zero
    private var held: [CGPoint] = []  // the first moments of a touch, until it is clear no second finger is coming
    private var began = 0.0
    private var waitingForLift = false
    private var home: CGPoint?

    /// Holds the pointer still over the page: touches go to the view under it, and it must not wander while drawing.
    func start(holding window: NSWindow?) {
        guard !active else { return }
        active = true
        if let window {
            home = CGEvent(source: nil)?.location
            let f = window.convertToScreen(area())
            CGWarpMouseCursorPosition(CGPoint(x: f.midX, y: NSScreen.screens[0].frame.maxY - f.midY))
            CGAssociateMouseAndMouseCursorPosition(0)
            NSCursor.hide()
        }
        onChange()
    }

    func stop() {
        guard active else { return }
        lift()
        active = false
        waitingForLift = false
        if let home {
            CGWarpMouseCursorPosition(home)
            CGAssociateMouseAndMouseCursorPosition(1)
            NSCursor.unhide()
            self.home = nil
        }
        onChange()
    }

    func touches(_ fingers: [FingerTouch], at time: Double = ProcessInfo.processInfo.systemUptime) {
        guard active else { return }
        if let pad = fingers.first?.pad, pad.height > 0, abs(aspect - pad.width / pad.height) > 0.01 {
            aspect = pad.width / pad.height
            onChange()
        }
        guard !fingers.isEmpty else {
            lift()
            waitingForLift = false
            return
        }
        if fingers.count > 1 {  // scroll or zoom: what the first finger left is not ink yet
            if !down { held = [] }
            lift()
            waitingForLift = true
            return
        }
        guard !waitingForLift else { return }
        let finger = fingers[0], f = area(), p = CGPoint(x: f.minX + finger.position.x * f.width, y: f.minY + finger.position.y * f.height)
        if pen != finger.id {
            lift()
            pen = finger.id
            began = time
        }
        at = p
        if down { return point(.move, p) }
        held.append(p)
        if time - began > 0.05 || hypot(p.x - held[0].x, p.y - held[0].y) > 6 { press() }
    }

    private func press() {
        guard let first = held.first else { return }
        point(.down, first)
        held.dropFirst().forEach { point(.move, $0) }
        held = []
        down = true
    }

    private func lift() {
        press()
        if down { point(.up, at) }
        down = false
        pen = nil
    }
}
