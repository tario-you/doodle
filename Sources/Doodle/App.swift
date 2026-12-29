import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Corner marks around the part of the page the trackpad, pen tablet or phone covers. A phone's can be dragged by a corner.
final class FrameMarks: NSView {
    private let marks = CAShapeLayer()
    private var grips: [CGRect] = []
    var onDrag: (CGFloat, CGFloat) -> Void = { _, _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        marks.fillColor = nil
        marks.lineWidth = 2
        marks.lineCap = .round
        marks.lineJoin = .round
        marks.opacity = 0
        layer?.addSublayer(marks)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        return grips.contains { $0.contains(p) } ? self : nil
    }

    override func mouseDown(with event: NSEvent) { NSCursor.closedHand.push() }
    override func mouseDragged(with event: NSEvent) { onDrag(event.deltaX, event.deltaY) }
    override func mouseUp(with event: NSEvent) { NSCursor.pop() }
    override func resetCursorRects() { grips.forEach { addCursorRect($0, cursor: .openHand) } }

    func show(_ rect: CGRect?, movable: Bool = false) {
        let corners = rect.map { r in [r.minX, r.maxX].flatMap { x in [r.minY, r.maxY].map { CGPoint(x: x, y: $0) } } } ?? []
        grips = movable ? corners.map { CGRect(x: $0.x - 18, y: $0.y - 18, width: 36, height: 36) } : []
        window?.invalidateCursorRects(for: self)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            marks.strokeColor = NSColor.tertiaryLabelColor.cgColor
        }
        marks.opacity = rect == nil ? 0 : 1
        guard let r = rect else { return }
        let path = CGMutablePath(), arm: CGFloat = 22, radius: CGFloat = 12
        for (x, dx) in [(r.minX, 1.0), (r.maxX, -1.0)] {
            for (y, dy) in [(r.minY, 1.0), (r.maxY, -1.0)] {
                path.move(to: CGPoint(x: x + dx * arm, y: y))
                path.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x, y: y + dy * arm), radius: radius)
                path.addLine(to: CGPoint(x: x, y: y + dy * arm))
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        marks.path = path
        CATransaction.commit()
    }
}

final class RootView: NSView {
    var onLayout: () -> Void = {}
    override func layout() {
        super.layout()
        onLayout()
    }
}

final class Doodle: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let canvas = CanvasView()
    let state = ToolbarState()
    var server = PhoneServer()
    lazy var trackpad = Trackpad(canvas: canvas)
    let pen = PenTablet()
    private var penDown: PenTarget?
    private var penNear = false
    private var penButton = false
    private var lastPen = Ink.black
    let scroll = NSScrollView()
    let marks = FrameMarks(frame: .zero)
    private var bar: NSView!
    let root = RootView(frame: NSRect(x: 0, y: 0, width: 1120, height: 760))
    var window: NSWindow!
    var saves = true

    /// The doodle in a note that is open now; nil is the scratch page.
    private(set) var note: URL?
    private var phoneAspect: CGFloat = 0.5
    private var phoneView: CGRect?  // the part of the page the phone shows, in page coordinates
    private var phonePressure = false
    private var saveTimer: Timer?

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSEvent.isMouseCoalescingEnabled = false
        let size = UserDefaults.standard.double(forKey: "size")
        if Ink.sizes.contains(size) { setSize(size) }
        if window == nil { build() }
        NSApp.mainMenu = menu()
        window.center()
        window.setFrameAutosaveName("Doodle")
        window.makeKeyAndOrderFront(nil)
        root.layoutSubtreeIfNeeded()
        if note == nil {
            if let path = UserDefaults.standard.string(forKey: "note"), let strokes = NoteFile.read(URL(fileURLWithPath: path)) {
                show(strokes, note: URL(fileURLWithPath: path))  // where you left off
            } else { openScratch(nil) }
        }
        window.makeFirstResponder(canvas)
        NSApp.activate()
        if UserDefaults.standard.bool(forKey: "phoneUsed") { server.start() }  // a page left open on the phone reconnects
    }

    // MARK: Pages

    /// doodle://open?file=/path/to/Doodle.svg, from a note.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            let link = URLComponents(url: url, resolvingAgainstBaseURL: false)
            guard link?.host == "open", let path = link?.queryItems?.first(where: { $0.name == "file" })?.value else { continue }
            let file = URL(fileURLWithPath: path).standardizedFileURL
            guard let strokes = NoteFile.read(file) else { continue }
            show(strokes, note: file)
        }
    }

    @objc func openScratch(_ sender: Any?) {
        let saved = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode([Stroke].self, from: $0) }
        show(saved ?? [], note: nil)
    }

    private func show(_ strokes: [Stroke], note new: URL?) {
        if window == nil { build() }
        if saveTimer != nil { save() }
        let same = note == new && new != nil
        note = new
        if saves { UserDefaults.standard.set(new?.path, forKey: "note") }
        // Ink drawn by an older version is redrawn in the note the way it looks here.
        if let new, !strokes.isEmpty, let svg = try? NoteFile.svg(strokes), svg != (try? String(contentsOf: new, encoding: .utf8)) {
            try? NoteFile.write(strokes, to: new)
        }
        if !same {
            phoneView = nil
            canvas.load(strokes)
            saveTimer?.invalidate()  // loading is not an edit
            saveTimer = nil
        }
        window.title = new?.deletingPathExtension().lastPathComponent ?? "Doodle"
        window.titleVisibility = new == nil ? .hidden : .visible
        root.layoutSubtreeIfNeeded()
        if !same { center() }
        if server.connected { sendScene() }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func build() {
        scroll.documentView = canvas
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.1
        scroll.maxMagnification = 8
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in
            self?.updateMarks()
        }

        bar = NSHostingView(rootView: Toolbar(
            state: state,
            pick: { [weak self] in self?.pick($0) },
            trackpad: { [weak self] in self?.toggleTrackpad() },
            phone: { [weak self] in self?.showPhone() },
            resize: { [weak self] in self?.setSize($0) },
            undo: { [weak self] in self?.canvas.undo() }))
        for view in [scroll, marks, bar!] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([scroll, marks].flatMap { [
            $0.topAnchor.constraint(equalTo: root.topAnchor), $0.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            $0.leadingAnchor.constraint(equalTo: root.leadingAnchor), $0.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ] } + [bar.centerXAnchor.constraint(equalTo: root.centerXAnchor), bar.bottomAnchor.constraint(equalTo: root.bottomAnchor)])

        window = NSWindow(contentRect: root.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Doodle"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentMinSize = NSSize(width: 560, height: 420)
        window.collectionBehavior = [.fullScreenPrimary]
        window.isReleasedWhenClosed = false
        window.contentView = root
        window.delegate = self

        root.onLayout = { [weak self] in self?.updateMarks() }
        canvas.onKey = { [weak self] in self?.key($0) ?? false }
        canvas.onEdit = { [weak self] in self?.edited($0) }
        canvas.onAppearance = { [weak self] in
            guard let self else { return }
            updateMarks()
            server.send(style().merging(["t": "style"]) { a, _ in a })
        }
        marks.onDrag = { [weak self] dx, dy in
            guard let self, let v = phoneView else { return }
            phoneView = v.offsetBy(dx: dx / scroll.magnification, dy: dy / scroll.magnification)
            updateMarks()
            if let m = viewMessage() { server.send(m) }
        }
        trackpad.frame = { [weak self] in self?.frame(aspect: self?.trackpad.aspect ?? 1.6) ?? .zero }
        trackpad.onChange = { [weak self] in
            guard let self else { return }
            state.trackpad = trackpad.active
            updateMarks()
        }
        pen.onReport = { [weak self] in self?.penSaid($0) }
        server.onChange = { [weak self] in self?.phoneChanged() }
        server.onMessage = { [weak self] in self?.phoneSaid($0) }
    }

    func center() {
        let size = scroll.contentView.bounds.size
        var c = CGPoint(x: CanvasView.side / 2, y: CanvasView.side / 2)
        if let r = canvas.contentRect { c = CGPoint(x: r.midX, y: r.midY) }
        canvas.scroll(CGPoint(x: c.x - size.width / 2, y: c.y - size.height / 2))
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { trackpad.stop(); pen.stop(); save() }
    func windowDidResignKey(_ notification: Notification) { trackpad.stop() }

    // MARK: Pen tablet: the tablet is this window while Doodle is in front, and the whole screen otherwise

    func applicationDidBecomeActive(_ notification: Notification) { holdPen() }
    func applicationDidResignActive(_ notification: Notification) { holdPen() }
    func windowDidMiniaturize(_ notification: Notification) { holdPen() }
    func windowDidDeminiaturize(_ notification: Notification) { holdPen() }
    func windowWillBeginSheet(_ notification: Notification) { pen.stop() }
    func windowDidEndSheet(_ notification: Notification) { holdPen() }

    private func holdPen() {
        NSApp.isActive && saves && window != nil && !window.isMiniaturized && window.attachedSheet == nil ? pen.start() : pen.stop()
    }

    private enum PenTarget { case page, control(NSWindow) }

    /// The part of the window the tablet covers: the largest area of the tablet's shape that fits. So all of the tablet
    /// draws and circles stay round, in a tall window too.
    var penArea: CGRect {
        let b = root.bounds, w = min(b.width, b.height * pen.aspect), h = w / pen.aspect
        return CGRect(x: b.midX - w / 2, y: b.midY - h / 2, width: w, height: h)
    }

    /// Where a spot on the tablet lands in the window. The last point stays inside, where clicks still count.
    func penPoint(_ at: CGPoint) -> CGPoint {
        let a = penArea
        return CGPoint(x: min(a.minX + at.x * a.width, a.maxX - 1), y: max(a.maxY - at.y * a.height, a.minY + 1))
    }

    func penSaid(_ report: PenTablet.Report?) {
        let near = report != nil && !trackpad.active
        if near != penNear {
            penNear = near
            updateMarks()
        }
        guard let report, near else { return penUp(at: nil) }
        if report.button != penButton {
            penButton = report.button
            if penButton { pick(state.ink == .eraser ? lastPen : .eraser) }  // on the press: the eraser, or back to the last colour
        }
        let inRoot = penPoint(report.at), inWindow = root.convert(inRoot, to: nil), screen = window.convertPoint(toScreen: inWindow)
        let onPage = canvas.convert(inRoot, from: root)
        if NSApp.isActive { CGWarpMouseCursorPosition(CGPoint(x: screen.x, y: NSScreen.screens[0].frame.maxY - screen.y)) }
        switch (penDown, report.tip) {
        case (nil, let tip):
            // A popover, such as the line widths, is a window of its own above this one.
            let over = NSApp.window(withWindowNumber: NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0)) ?? window!
            // All but the toolbar and the window's own buttons is paper, its title bar and resize edges too.
            let hit = window.contentView?.superview?.hitTest(inWindow)
            let page = over == window && !(hit is NSControl) && hit?.isDescendant(of: bar) != true
            (page ? NSCursor.crosshair : .arrow).set()
            guard tip else { return }
            penDown = page ? .page : .control(over)
            if page {
                canvas.begin(.pointer, at: onPage, pressure: report.pressure)
            } else { click(.leftMouseDown, in: over, at: screen) }
        case (.page, true): canvas.extend(.pointer, to: onPage, pressure: report.pressure)
        case (.control(let over), true): click(.leftMouseDragged, in: over, at: screen)
        case (_, false): penUp(at: screen)
        }
    }

    private func penUp(at screen: CGPoint?) {
        switch penDown {
        case .page: canvas.end(.pointer)
        case .control(let over): click(.leftMouseUp, in: over, at: screen ?? NSEvent.mouseLocation)
        case nil: break
        }
        penDown = nil
    }

    /// Through the app's own queue, where a button that is being pressed looks for the release.
    private func click(_ type: NSEvent.EventType, in over: NSWindow, at screen: CGPoint) {
        NSEvent.mouseEvent(with: type, location: over.convertPoint(fromScreen: screen), modifierFlags: [],
                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: over.windowNumber, context: nil,
                           eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            .map { NSApp.postEvent($0, atStart: false) }
    }

    // MARK: Tools

    func pick(_ ink: Ink) {
        if ink != .eraser { lastPen = ink }
        canvas.ink = ink
        state.ink = ink
        server.send(style().merging(["t": "style"]) { a, _ in a })
    }

    func setSize(_ size: Double) {
        canvas.size = size
        state.size = size
        if saves { UserDefaults.standard.set(size, forKey: "size") }
        server.send(style().merging(["t": "style"]) { a, _ in a })
    }

    private func stepSize(_ by: Int) {
        let i = (Ink.sizes.firstIndex(of: state.size) ?? 1) + by
        if Ink.sizes.indices.contains(i) { setSize(Ink.sizes[i]) }
    }

    func toggleTrackpad() {
        if trackpad.active { return trackpad.stop() }
        NSApp.activate()  // esc must reach this window, since the pointer is held
        window.makeKeyAndOrderFront(nil)
        trackpad.start()
    }

    func showPhone() {
        server.start()
        phoneChanged()
        state.showCode.toggle()
    }

    private func key(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        if event.keyCode == 53 {
            guard trackpad.active else { return false }
            trackpad.stop()
            return true
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "t": toggleTrackpad()
        case "e": pick(.eraser)
        case "[": stepSize(-1)
        case "]": stepSize(1)
        case "1", "2", "3", "4": pick(Ink.pens[Int(event.charactersIgnoringModifiers!)! - 1])
        default: return false
        }
        return true
    }

    // MARK: Where the trackpad or phone lands on the page

    /// The largest area of this shape that is clear of the title bar and toolbar.
    private func area(aspect: CGFloat) -> CGRect {
        let free = CGRect(x: 28, y: 92, width: max(root.bounds.width - 56, 50), height: max(root.bounds.height - 132, 50))
        let w = min(free.width, free.height * aspect), h = w / aspect
        return CGRect(x: free.midX - w / 2, y: free.midY - h / 2, width: w, height: h)
    }

    func frame(aspect: CGFloat) -> CGRect { canvas.convert(area(aspect: aspect), from: root) }

    private func updateMarks() {
        if trackpad.active {
            marks.show(area(aspect: trackpad.aspect))
        } else if penNear {
            marks.show(penArea.insetBy(dx: 6, dy: 6))
        } else if server.connected, let v = phoneView {
            marks.show(marks.convert(v, from: canvas), movable: true)
        } else {
            marks.show(nil)
        }
    }

    private func edited(_ edit: Edit) {
        state.canUndo = canvas.canUndo
        switch edit {
        case .added(let stroke, let source): server.send(["t": "add", "stroke": wire(stroke), "mine": source == .phone])
        case .removed(let ids): server.send(["t": "gone", "ids": ids])
        case .reset: if server.connected { sendScene() }
        }
        guard saves else { return }
        saveTimer?.invalidate()
        saveTimer = .scheduledTimer(withTimeInterval: note == nil ? 1 : 0.15, repeats: false) { [weak self] _ in self?.save() }
    }

    // MARK: Phone

    private func phoneChanged() {
        if server.connected, !state.phone {
            state.showCode = false
            if saves { UserDefaults.standard.set(true, forKey: "phoneUsed") }
        }
        state.phone = server.connected
        state.url = server.url
        state.failure = server.failure
        if !server.connected {
            state.lag = nil
            canvas.showFinger(at: nil)
        }
        updateMarks()
    }

    private func phoneSaid(_ m: [String: Any]) {
        let p = (m["p"] as? [NSNumber])?.map(\.doubleValue) ?? []
        func number(_ key: String) -> Double? { (m[key] as? NSNumber)?.doubleValue }
        switch m["t"] as? String {
        case "hello":
            if let a = number("aspect"), a.isFinite { phoneAspect = min(max(a, 0.2), 5) }
            if number("w") == nil || !readView(number) {
                phoneView = phoneView ?? frame(aspect: phoneAspect)
            }
            updateMarks()
            sendScene()
            server.send(["t": "hosts", "hosts": PhoneServer.addresses])
        case "size": sendScene()  // an older page: any message with a version makes it reload
        case "view":
            guard readView(number), let v = phoneView else { return }
            let seen = canvas.visibleRect
            if !seen.contains(v), v.width < seen.width, v.height < seen.height { canvas.scrollToVisible(v) }  // follow the phone
            updateMarks()
        case "aim" where p.count >= 2:
            canvas.showFinger(at: CGPoint(x: p[0], y: p[1]))
        case "lift" where p.count >= 2:
            canvas.showFinger(at: CGPoint(x: p[0], y: p[1]), .lifted)
        case "begin" where p.count == 3:
            canvas.showFinger(at: CGPoint(x: p[0], y: p[1]), .drawing)
            phonePressure = m["real"] as? Bool ?? false
            canvas.begin(.phone, at: CGPoint(x: p[0], y: p[1]), pressure: phonePressure ? p[2] : nil,
                         ink: (m["ink"] as? String).flatMap(Ink.init), width: number("w").map { min(max($0, 0.05), 500) })
        case "move" where p.count % 3 == 0:
            let ahead = (m["q"] as? [NSNumber])?.map(\.doubleValue) ?? []
            canvas.extend(.phone, by: p, ahead: ahead.count == 3 ? ahead : [])
            let tip = ahead.count == 3 ? ahead : Array(p.suffix(3))
            if tip.count == 3 { canvas.showFinger(at: CGPoint(x: tip[0], y: tip[1]), .drawing) }
        case "erase": canvas.erase(.phone, ids: Set(m["ids"] as? [Int] ?? []))
        case "end": canvas.end(.phone)
        case "cancel": canvas.cancel(.phone)
        case "ink": if let ink = (m["ink"] as? String).flatMap(Ink.init) { pick(ink) }
        case "width": if let w = number("width"), Ink.sizes.contains(w) { setSize(w) }
        case "undo": canvas.undo()
        case "ping":
            if let rtt = number("rtt"), rtt >= 0, let p90 = number("p90") {
                state.lag = String(format: "%@, %.0f ms (slowest tenth %.0f ms)", server.cable ? "Cable" : "Wi-Fi", rtt / 2, p90 / 2)
            }
        default: break
        }
    }

    private func readView(_ number: (String) -> Double?) -> Bool {
        guard let x = number("x"), let y = number("y"), let w = number("w"), let h = number("h"),
              [x, y, w, h].allSatisfy(\.isFinite), w > 1, h > 1 else { return false }
        phoneView = CGRect(x: x, y: y, width: w, height: h)
        return true
    }

    private func viewMessage() -> [String: Any]? {
        phoneView.map { ["t": "view", "x": $0.minX, "y": $0.minY, "w": $0.width] }
    }

    private func wire(_ s: Stroke) -> [String: Any] {
        ["id": s.id, "i": s.ink.rawValue, "w": s.width, "real": s.hasPressure, "p": s.points.map { ($0 * 100).rounded() / 100 }]
    }

    private func style() -> [String: Any] {
        let dark = canvas.isDark
        let colors = Dictionary(uniqueKeysWithValues: Ink.allCases.map { ($0.rawValue, String(format: "#%06x", $0.hex(dark: dark))) })
        return ["colors": colors, "dark": dark, "ink": state.ink.rawValue, "width": state.size, "sizes": Ink.sizes]
    }

    private func sendScene() {
        if phoneView == nil { phoneView = frame(aspect: phoneAspect) }
        var m = style()
        m["t"] = "scene"
        m["version"] = server.version
        m["strokes"] = canvas.strokes.map(wire)
        m["view"] = viewMessage()
        server.send(m)
        updateMarks()
    }

    // MARK: Saving

    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Doodle/page.json")

    private func save() {
        saveTimer?.invalidate()
        saveTimer = nil
        guard saves else { return }
        if let note {
            do { try NoteFile.write(canvas.strokes, to: note) } catch { NSAlert(error: error).beginSheetModal(for: window) }
            return
        }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(canvas.strokes).write(to: Self.file, options: .atomic)
    }

    @objc func export(_ sender: Any?) {
        guard let rect = canvas.contentRect else { return }
        trackpad.stop()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = window.title + ".png"
        panel.allowedContentTypes = [.png]
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                guard let data = canvas.png(of: rect) else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: url)
            } catch { NSAlert(error: error).beginSheetModal(for: window) }
        }
    }

    // MARK: Menu

    @objc func undo(_ sender: Any?) { canvas.undo() }
    @objc func redo(_ sender: Any?) { canvas.redo() }
    @objc func clear(_ sender: Any?) { canvas.clear() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo): canvas.canUndo
        case #selector(redo): canvas.canRedo
        case #selector(clear), #selector(export): !canvas.strokes.isEmpty
        default: true
        }
    }

    private func menu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String, NSEvent.ModifierFlags, AnyObject?)]) {
            let menu = NSMenu(title: title)
            for (name, action, key, flags, target) in items {
                let item = menu.addItem(withTitle: name, action: action, keyEquivalent: key)
                item.keyEquivalentModifierMask = flags
                item.target = target
            }
            let holder = NSMenuItem()
            holder.submenu = menu
            main.addItem(holder)
        }
        add("Doodle", [("About Doodle", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "", [], nil),
                       ("Hide Doodle", #selector(NSApplication.hide(_:)), "h", .command, nil),
                       ("Quit Doodle", #selector(NSApplication.terminate(_:)), "q", .command, nil)])
        add("File", [("Scratch Page", #selector(openScratch), "0", .command, self),
                     ("Export as PNG…", #selector(export), "s", .command, self),
                     ("Close", #selector(NSWindow.performClose(_:)), "w", .command, nil)])
        add("Edit", [("Undo", #selector(undo), "z", .command, self), ("Redo", #selector(redo), "z", [.command, .shift], self),
                     ("Clear Page", #selector(clear), "\u{8}", .command, self)])
        add("View", [("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control], nil)])
        return main
    }
}

@main
enum Main {
    static func main() {
        let app = NSApplication.shared
        let doodle = Doodle()
        app.setActivationPolicy(.regular)
        app.delegate = doodle
        withExtendedLifetime(doodle) { app.run() }
    }
}
