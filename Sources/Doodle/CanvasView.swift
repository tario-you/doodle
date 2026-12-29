import AppKit

enum InputSource: Hashable { case pointer, trackpad, phone }

/// What changed on the page, so a phone can be told only that.
enum Edit {
    case added(Stroke, InputSource?)
    case removed([Int])
    case reset
}

/// The paper. Every stroke is one CAShapeLayer, so ink stays sharp at any zoom and only the live stroke is redrawn.
final class CanvasView: NSView {
    static let side: CGFloat = 20_000

    final class Item {
        let stroke: Stroke
        let layer: CAShapeLayer
        let bounds: CGRect
        init(_ stroke: Stroke, _ layer: CAShapeLayer) {
            self.stroke = stroke
            self.layer = layer
            bounds = stroke.bounds
        }
    }

    private enum Action {
        case add([Item])
        case remove([Item])
    }

    /// In drawing order, which is also id order.
    private var items: [Item] = []
    private var live: [InputSource: (stroke: Stroke, layer: CAShapeLayer)] = [:]
    private var erasing: [InputSource: (at: CGPoint, gone: [Item])] = [:]
    private var undoStack: [Action] = []
    private var redoStack: [Action] = []
    private var nextID = 1
    private let ring = CAShapeLayer()
    private let dot = CAShapeLayer()

    var ink: Ink = .black
    var size = Ink.defaultSize
    var onEdit: (Edit) -> Void = { _ in }
    var onAppearance: () -> Void = {}
    var onKey: (NSEvent) -> Bool = { _ in false }
    var onTouches: ([FingerTouch]) -> Void = { _ in }
    var trackpadActive = false
    private var tabletEraser = false

    var strokes: [Stroke] { items.map(\.stroke) }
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
        ring.fillColor = nil
        ring.zPosition = 1
        ring.isHidden = true
        ring.actions = ["path": NSNull(), "hidden": NSNull()]
        layer?.addSublayer(ring)
        dot.zPosition = 2
        dot.isHidden = true
        dot.actions = ["position": NSNull(), "path": NSNull(), "hidden": NSNull(), "fillColor": NSNull()]
        layer?.addSublayer(dot)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Drawing, shared by every input

    func begin(_ source: InputSource, at p: CGPoint, pressure: Double? = nil, ink: Ink? = nil, width: Double? = nil) {
        end(source)
        let ink = ink ?? self.ink
        if ink == .eraser {
            erasing[source] = (p, [])
            erase(source, to: p)
            return
        }
        let stroke = Stroke(id: nextID, ink: ink, width: width ?? size, hasPressure: pressure != nil,
                            points: [p.x, p.y, pressure ?? 0.5])
        nextID += 1
        let layer = makeLayer(stroke)
        self.layer?.addSublayer(layer)
        live[source] = (stroke, layer)
    }

    func extend(_ source: InputSource, to p: CGPoint, pressure: Double? = nil) {
        if erasing[source] != nil { return erase(source, to: p) }
        extend(source, by: [p.x, p.y, pressure ?? 0.5])
    }

    /// Adds flat [x, y, pressure, ...]. `ahead` is where the pen will be by the time this is on screen:
    /// it is drawn now and replaced by the real points when they come.
    func extend(_ source: InputSource, by points: [Double], ahead: [Double] = []) {
        guard var item = live[source] else { return }
        item.stroke.points += points
        live[source] = item
        var shown = item.stroke
        shown.points += ahead
        setPath(shown.path, on: item.layer)
    }

    func end(_ source: InputSource) {
        if let pass = erasing.removeValue(forKey: source) {
            ring.isHidden = true
            if !pass.gone.isEmpty { record(.remove(pass.gone)) }
        }
        guard let done = live.removeValue(forKey: source) else { return }
        setPath(done.stroke.path, on: done.layer)
        let item = Item(done.stroke, done.layer)
        insert([item])
        record(.add([item]))
        onEdit(.added(item.stroke, source))
    }

    func cancel(_ source: InputSource) {
        live.removeValue(forKey: source)?.layer.removeFromSuperlayer()
        if let pass = erasing.removeValue(forKey: source) {
            ring.isHidden = true
            if !pass.gone.isEmpty {
                insert(pass.gone)
                onEdit(.reset)
            }
        }
    }

    // MARK: Where the phone's finger is

    enum Finger { case aiming, drawing, lifted }

    /// The dot that shows where the finger is, so nobody has to look at the phone. nil hides it.
    func showFinger(at p: CGPoint?, _ finger: Finger = .aiming) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        dot.isHidden = p == nil
        guard let p else { return }
        let r = (finger == .drawing ? 4 : 7) / zoom
        dot.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r), transform: nil)
        dot.position = p
        dot.fillColor = (ink == .eraser ? Ink.black : ink).color(dark: isDark).cgColor
        dot.strokeColor = Ink.blue.color(dark: isDark).withAlphaComponent(0.45).cgColor
        dot.lineWidth = 6 / zoom
        dot.opacity = finger == .lifted ? 0.4 : 1
    }

    // MARK: Eraser: a touch takes the whole stroke

    private var eraserRadius: CGFloat { 9 / zoom }

    private func erase(_ source: InputSource, to p: CGPoint) {
        guard let from = erasing[source]?.at else { return }
        erasing[source]?.at = p
        let r = eraserRadius
        ring.path = CGPath(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r), transform: nil)
        ring.lineWidth = 1.5 / zoom
        ring.strokeColor = Ink.black.color(dark: isDark).withAlphaComponent(0.45).cgColor
        ring.isHidden = false
        let steps = max(1, Int(hypot(p.x - from.x, p.y - from.y) / r))
        var hit = Set<Int>()
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let q = CGPoint(x: from.x + (p.x - from.x) * t, y: from.y + (p.y - from.y) * t)
            for item in items where !hit.contains(item.stroke.id) && item.bounds.insetBy(dx: -r, dy: -r).contains(q)
                && item.stroke.isTouched(at: q, radius: r) { hit.insert(item.stroke.id) }
        }
        erase(source, ids: hit)
    }

    /// The phone finds what it touched itself, so its page and this one cannot disagree.
    func erase(_ source: InputSource, ids: Set<Int>) {
        let gone = items.filter { ids.contains($0.stroke.id) }
        guard erasing[source] != nil, !gone.isEmpty else { return }
        erasing[source]?.gone += gone
        remove(gone)
        onEdit(.removed(gone.map(\.stroke.id)))
    }

    // MARK: History

    private func record(_ action: Action) {
        undoStack.append(action)
        redoStack = []
    }

    func load(_ saved: [Stroke]) {
        for source in [InputSource.pointer, .trackpad, .phone] { cancel(source) }
        remove(items)
        undoStack = []
        redoStack = []
        insert(saved.map { s in
            var s = s
            s.id = nextID
            nextID += 1
            return Item(s, makeLayer(s))
        })
        onEdit(.reset)
    }

    func undo() {
        guard let action = undoStack.popLast() else { return }
        switch action {
        case .add(let i): remove(i)
        case .remove(let i): insert(i)
        }
        redoStack.append(action)
        onEdit(.reset)
    }

    func redo() {
        guard let action = redoStack.popLast() else { return }
        switch action {
        case .add(let i): insert(i)
        case .remove(let i): remove(i)
        }
        undoStack.append(action)
        onEdit(.reset)
    }

    func clear() {
        guard !items.isEmpty else { return }
        record(.remove(items))
        remove(items)
        onEdit(.reset)
    }

    private func insert(_ new: [Item]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for item in new {
            let at = items.firstIndex { $0.stroke.id > item.stroke.id } ?? items.count
            if at < items.count { layer?.insertSublayer(item.layer, below: items[at].layer) } else { layer?.addSublayer(item.layer) }
            items.insert(item, at: at)
            item.layer.fillColor = item.stroke.ink.color(dark: isDark).cgColor
        }
        CATransaction.commit()
    }

    private func remove(_ old: [Item]) {
        let ids = Set(old.map(\.stroke.id))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        old.forEach { $0.layer.removeFromSuperlayer() }
        CATransaction.commit()
        items.removeAll { ids.contains($0.stroke.id) }
    }

    // MARK: Layers

    private func makeLayer(_ stroke: Stroke) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.actions = ["path": NSNull(), "fillColor": NSNull(), "contents": NSNull()]
        layer.fillColor = stroke.ink.color(dark: isDark).cgColor
        layer.path = stroke.path
        return layer
    }

    private func setPath(_ path: CGPath, on layer: CAShapeLayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.path = path
        CATransaction.commit()
    }

    override func updateLayer() {
        layer?.backgroundColor = Ink.eraser.color(dark: isDark).cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        for item in items { item.layer.fillColor = item.stroke.ink.color(dark: isDark).cgColor }
        for item in live.values { item.layer.fillColor = item.stroke.ink.color(dark: isDark).cgColor }
        onAppearance()
    }

    // MARK: Export

    /// Bounds of all pen ink plus a margin.
    var contentRect: CGRect? {
        let r = items.filter { $0.stroke.ink != .eraser }.reduce(CGRect.null) { $0.union($1.bounds) }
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
        for item in items where item.bounds.intersects(rect) {
            c.setFillColor(item.stroke.ink.color(dark: isDark).cgColor)
            c.addPath(item.stroke.path)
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
