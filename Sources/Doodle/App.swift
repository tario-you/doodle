import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Corner marks around the part of the page the trackpad or phone covers.
final class FrameMarks: NSView {
    private let marks = CAShapeLayer()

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
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ rect: CGRect?) {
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
    let scroll = NSScrollView()
    let marks = FrameMarks(frame: .zero)
    let root = RootView(frame: NSRect(x: 0, y: 0, width: 1120, height: 760))
    var window: NSWindow!
    var saves = true

    private var phoneAspect: CGFloat = 0.5
    private var phoneFrame = CGRect.zero  // held for the length of a stroke
    private var phoneDrawing = false
    private var sceneQueued = false
    private var saveTimer: Timer?

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSEvent.isMouseCoalescingEnabled = false
        build()
        NSApp.mainMenu = menu()
        window.center()
        window.setFrameAutosaveName("Doodle")
        window.makeKeyAndOrderFront(nil)
        root.layoutSubtreeIfNeeded()
        if let data = try? Data(contentsOf: Self.file), let saved = try? JSONDecoder().decode([Stroke].self, from: data) {
            canvas.load(saved)
        }
        center()
        window.makeFirstResponder(canvas)
        NSApp.activate()
        if UserDefaults.standard.bool(forKey: "phoneUsed") { server.start() }  // a page left open on the phone reconnects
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
            self?.viewMoved()
        }

        let bar = NSHostingView(rootView: Toolbar(
            state: state,
            pick: { [weak self] in self?.pick($0) },
            trackpad: { [weak self] in self?.toggleTrackpad() },
            phone: { [weak self] in self?.showPhone() },
            undo: { [weak self] in self?.canvas.undo() }))
        for view in [scroll, marks, bar] as [NSView] {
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

        root.onLayout = { [weak self] in self?.viewMoved() }
        canvas.onKey = { [weak self] in self?.key($0) ?? false }
        canvas.onChange = { [weak self] in self?.changed() }
        trackpad.frame = { [weak self] in self?.frame(aspect: self?.trackpad.aspect ?? 1.6) ?? .zero }
        trackpad.onChange = { [weak self] in
            guard let self else { return }
            state.trackpad = trackpad.active
            updateMarks()
        }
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
    func applicationWillTerminate(_ notification: Notification) { trackpad.stop(); save() }
    func windowDidResignKey(_ notification: Notification) { trackpad.stop() }

    // MARK: Tools

    func pick(_ ink: Ink) {
        canvas.ink = ink
        state.ink = ink
        queueScene()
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
        marks.show(trackpad.active ? area(aspect: trackpad.aspect) : server.connected ? area(aspect: phoneAspect) : nil)
    }

    private func viewMoved() {
        updateMarks()
        queueScene()
    }

    private func changed() {
        state.canUndo = canvas.canUndo
        updateMarks()
        queueScene()
        guard saves else { return }
        saveTimer?.invalidate()
        saveTimer = .scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in self?.save() }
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
        updateMarks()
    }

    private func phoneSaid(_ m: [String: Any]) {
        let p = (m["p"] as? [NSNumber])?.map(\.doubleValue) ?? []
        let real = m["real"] as? Bool ?? false
        func point(_ i: Int) -> CGPoint {
            CGPoint(x: phoneFrame.minX + p[i] * phoneFrame.width, y: phoneFrame.minY + p[i + 1] * phoneFrame.width)
        }
        switch m["t"] as? String {
        case "size":
            if let a = m["aspect"] as? NSNumber, a.doubleValue.isFinite { phoneAspect = min(max(a.doubleValue, 0.2), 5) }
            updateMarks()
            queueScene()
        case "begin" where p.count == 3:
            phoneFrame = frame(aspect: phoneAspect)
            phoneDrawing = true
            phonePressure = real
            canvas.begin(.phone, at: point(0), pressure: real ? p[2] : nil, ink: (m["ink"] as? String).flatMap(Ink.init))
        case "move" where phoneDrawing:
            for i in stride(from: 0, to: p.count - 2, by: 3) { canvas.extend(.phone, to: point(i), pressure: phonePressure ? p[i + 2] : nil) }
        case "end":
            phoneDrawing = false
            canvas.end(.phone)
        case "cancel":
            phoneDrawing = false
            canvas.cancel(.phone)
        case "ink":
            if let ink = (m["ink"] as? String).flatMap(Ink.init) { pick(ink) }
        case "undo": canvas.undo()
        default: break
        }
    }

    private var phonePressure = false

    /// Sends the phone what is on its part of the page, at most every 50 ms.
    private func queueScene() {
        guard server.connected, !sceneQueued else { return }
        sceneQueued = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            sceneQueued = false
            guard !phoneDrawing else { return }  // the end of the stroke queues another
            server.send(scene())
        }
    }

    func scene() -> [String: Any] {
        let f = frame(aspect: phoneAspect), dark = canvas.isDark, zoom = Double(scroll.magnification)
        func unit(_ v: Double) -> Double { (v * 1e5).rounded() / 1e5 }
        let strokes: [[String: Any]] = canvas.strokes.filter { $0.bounds.intersects(f) }.map { s in
            var p = s.points
            for i in stride(from: 0, to: p.count - 2, by: 3) {
                p[i] = unit((p[i] - f.minX) / f.width)
                p[i + 1] = unit((p[i + 1] - f.minY) / f.width)
            }
            return ["i": s.ink.rawValue, "w": s.width / f.width, "real": s.hasPressure, "p": p]
        }
        let colors = Dictionary(uniqueKeysWithValues: Ink.allCases.map { ($0.rawValue, String(format: "#%06x", $0.hex(dark: dark))) })
        return ["version": server.version, "strokes": strokes, "colors": colors, "dark": dark, "ink": state.ink.rawValue,
                "width": Ink.black.width / zoom / f.width, "eraserWidth": Ink.eraser.width / zoom / f.width]
    }

    // MARK: Saving

    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Doodle/page.json")

    private func save() {
        guard saves else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(canvas.strokes).write(to: Self.file, options: .atomic)
    }

    @objc func export(_ sender: Any?) {
        guard let rect = canvas.contentRect else { return }
        trackpad.stop()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Doodle.png"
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
        add("File", [("Export as PNG…", #selector(export), "s", .command, self),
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
