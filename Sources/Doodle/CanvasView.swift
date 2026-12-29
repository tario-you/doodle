import AppKit

enum InputSource: Hashable { case pointer, trackpad, phone }

/// The paper. Every stroke is one CAShapeLayer, so ink stays sharp at any zoom and only the live stroke is redrawn.
/// Undo history is from Napkin (alex-k03/napkin).
final class CanvasView: NSView {
    static let side: CGFloat = 20_000

    private enum Action {
        case stroke(Stroke)
        case clear([Stroke])
    }

    private(set) var strokes: [Stroke] = []
    private var layers: [CAShapeLayer] = []
    private var live: [InputSource: (stroke: Stroke, layer: CAShapeLayer)] = [:]
    private var undoStack: [Action] = []
    private var redoStack: [Action] = []

    var ink: Ink = .black
    var onChange: () -> Void = {}
    var onKey: (NSEvent) -> Bool = { _ in false }
    var onTouches: ([FingerTouch]) -> Void = { _ in }
    var trackpadActive = false
    private var tabletEraser = false

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
    private var zoom: Double { Double(enclosingScrollView?.magnification ?? 1) }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        wantsLayer = true
        allowedTouchTypes = [.indirect]
        wantsRestingTouches = false
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Drawing, shared by every input

    func begin(_ source: InputSource, at p: CGPoint, pressure: Double? = nil, ink: Ink? = nil) {
        end(source)
        let ink = ink ?? self.ink
        let stroke = Stroke(ink: ink, width: ink.width / zoom, hasPressure: pressure != nil,
                            points: [p.x, p.y, pressure ?? 0.5])
        let layer = makeLayer(stroke, finished: false)
        self.layer?.addSublayer(layer)
        live[source] = (stroke, layer)
    }

    func extend(_ source: InputSource, to p: CGPoint, pressure: Double? = nil) {
        guard var item = live[source] else { return }
        item.stroke.points += [p.x, p.y, pressure ?? 0.5]
        live[source] = item
        setPath(item.stroke.path(finished: false), on: item.layer)
    }

    func end(_ source: InputSource) {
        guard let item = live.removeValue(forKey: source) else { return }
        setPath(item.stroke.path(finished: true), on: item.layer)
        strokes.append(item.stroke)
        layers.append(item.layer)
        undoStack.append(.stroke(item.stroke))
        redoStack = []
        onChange()
    }

    func cancel(_ source: InputSource) {
        live.removeValue(forKey: source)?.layer.removeFromSuperlayer()
    }

    // MARK: History

    func load(_ saved: [Stroke]) {
        strokes = saved
        rebuild()
    }

    func undo() {
        guard let action = undoStack.popLast() else { return }
        switch action {
        case .stroke:
            strokes.removeLast()
            layers.removeLast().removeFromSuperlayer()
        case .clear(let old):
            strokes = old
            rebuild()
        }
        redoStack.append(action)
        onChange()
    }

    func redo() {
        guard let action = redoStack.popLast() else { return }
        switch action {
        case .stroke(let stroke): strokes.append(stroke)
        case .clear: strokes = []
        }
        rebuild()
        undoStack.append(action)
        onChange()
    }

    func clear() {
        guard !strokes.isEmpty else { return }
        undoStack.append(.clear(strokes))
        redoStack = []
        strokes = []
        rebuild()
        onChange()
    }

    // MARK: Layers

    private func makeLayer(_ stroke: Stroke, finished: Bool) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.actions = ["path": NSNull(), "fillColor": NSNull(), "contents": NSNull()]
        layer.fillColor = stroke.ink.color(dark: isDark).cgColor
        layer.path = stroke.path(finished: finished)
        return layer
    }

    private func setPath(_ path: CGPath, on layer: CAShapeLayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.path = path
        CATransaction.commit()
    }

    private func rebuild() {
        layers.forEach { $0.removeFromSuperlayer() }
        layers = strokes.map { makeLayer($0, finished: true) }
        layers.forEach { layer?.addSublayer($0) }
    }

    override func updateLayer() {
        layer?.backgroundColor = Ink.eraser.color(dark: isDark).cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        for (stroke, layer) in zip(strokes, layers) { layer.fillColor = stroke.ink.color(dark: isDark).cgColor }
        for item in live.values { item.layer.fillColor = item.stroke.ink.color(dark: isDark).cgColor }
        onChange()
    }

    // MARK: Export

    /// Bounds of all pen ink plus a margin.
    var contentRect: CGRect? {
        let r = strokes.filter { $0.ink != .eraser }.reduce(CGRect.null) { $0.union($1.bounds) }
        return r.isNull ? nil : r.insetBy(dx: -40, dy: -40).integral
    }

    func png(of rect: CGRect, scale: CGFloat = 2) -> Data? {
        let scale = min(scale, 8000 / max(rect.width, rect.height))
        guard let c = CGContext(data: nil, width: Int(rect.width * scale), height: Int(rect.height * scale),
                                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.setFillColor(Ink.eraser.color(dark: isDark).cgColor)
        c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
        c.translateBy(x: 0, y: CGFloat(c.height))
        c.scaleBy(x: scale, y: -scale)
        c.translateBy(x: -rect.minX, y: -rect.minY)
        for stroke in strokes where stroke.bounds.intersects(rect) {
            c.setFillColor(stroke.ink.color(dark: isDark).cgColor)
            c.addPath(stroke.path(finished: true))
            c.fillPath()
        }
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    // MARK: Mouse and drawing tablet

    private func sample(_ event: NSEvent) -> (CGPoint, Double?) {
        let tablet = event.subtype == .tabletPoint
        return (convert(event.locationInWindow, from: nil), tablet ? Double(event.pressure) : nil)
    }

    override func tabletProximity(with event: NSEvent) {
        tabletEraser = event.isEnteringProximity && event.pointingDeviceType == .eraser
    }

    override func mouseDown(with event: NSEvent) {
        guard !trackpadActive else { return }
        let (p, pressure) = sample(event)
        begin(.pointer, at: p, pressure: pressure, ink: tabletEraser ? .eraser : nil)
    }

    override func mouseDragged(with event: NSEvent) {
        let (p, pressure) = sample(event)
        extend(.pointer, to: p, pressure: pressure)
    }

    override func mouseUp(with event: NSEvent) { end(.pointer) }

    override func resetCursorRects() { addCursorRect(visibleRect, cursor: .crosshair) }

    override func keyDown(with event: NSEvent) {
        if !onKey(event) { super.keyDown(with: event) }
    }

    // MARK: Fingers on the trackpad

    override func touchesBegan(with event: NSEvent) { forward(event) }
    override func touchesMoved(with event: NSEvent) { forward(event) }
    override func touchesEnded(with event: NSEvent) { forward(event) }
    override func touchesCancelled(with event: NSEvent) { onTouches([]) }

    private func forward(_ event: NSEvent) {
        guard trackpadActive else { return }
        onTouches(event.touches(matching: .touching, in: self).filter { !$0.isResting }.map {
            FingerTouch(id: AnyHashable($0.identity as! NSObject), position: $0.normalizedPosition, pad: $0.deviceSize)
        })
    }
}
