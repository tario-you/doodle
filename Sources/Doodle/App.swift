import AppKit
import SwiftUI

/// Corner marks around the part of the page the trackpad, pen tablet or phone covers. A phone's can be dragged by a corner.
final class FrameMarks: NSView {
    private let marks = CAShapeLayer()
    private let dot = CAShapeLayer()  // where the phone's finger is, so nobody has to look at the phone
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
        dot.lineWidth = 6
        dot.isHidden = true
        layer?.addSublayer(dot)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        return grips.contains { $0.contains(p) } ? self : nil
    }

    override func viewDidChangeEffectiveAppearance() { tint() }
    private func tint() {
        effectiveAppearance.performAsCurrentDrawingAppearance { marks.strokeColor = NSColor.tertiaryLabelColor.cgColor }
    }

    enum Finger { case aiming, drawing, lifted }

    func showFinger(at p: CGPoint?, _ finger: Finger = .aiming) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        dot.isHidden = p == nil
        guard let p else { return }
        let r: CGFloat = finger == .drawing ? 4 : 7
        dot.path = CGPath(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r), transform: nil)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dot.fillColor = NSColor.labelColor.cgColor
            dot.strokeColor = NSColor.systemBlue.withAlphaComponent(0.45).cgColor
        }
        dot.opacity = finger == .lifted ? 0.4 : 1
    }

    override func mouseDown(with event: NSEvent) { NSCursor.closedHand.push() }
    override func mouseDragged(with event: NSEvent) { onDrag(event.deltaX, event.deltaY) }
    override func mouseUp(with event: NSEvent) { NSCursor.pop() }
    override func resetCursorRects() { grips.forEach { addCursorRect($0, cursor: .openHand) } }

    func show(_ rect: CGRect?, movable: Bool = false) {
        let corners = rect.map { r in [r.minX, r.maxX].flatMap { x in [r.minY, r.maxY].map { CGPoint(x: x, y: $0) } } } ?? []
        grips = movable ? corners.map { CGRect(x: $0.x - 18, y: $0.y - 18, width: 36, height: 36) } : []
        window?.invalidateCursorRects(for: self)
        tint()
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

final class Doodle: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let state = PhoneState()
    var server = PhoneServer()
    let trackpad = Trackpad()
    let pen = PenTablet()
    let marks = FrameMarks(frame: .zero)
    let catcher = TouchCatcher(frame: .zero)
    let root = RootView(frame: NSRect(x: 0, y: 0, width: 1120, height: 760))
    private(set) var page: Page!
    var window: NSWindow!
    var saves = true

    /// The doodle in a note that is open now; nil is the scratch page.
    private(set) var note: URL?
    let disk = Disk()
    private var penDown: PenTarget?
    private var pointed = 0.0  // when the Mac's pointer last went to the pen
    private var penNear = false
    private var hasTablet = false  // one has been plugged in, now or before: its marks stay, so he sees where it will draw
    private var phoneAspect: CGFloat = 0.5
    private var phoneView: CGRect?  // the part of the page the phone shows, in page coordinates
    private var finger: (at: CGPoint, FrameMarks.Finger)?  // in page coordinates
    private lazy var code: NSPopover = {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: PhoneCode(state: state))
        return popover
    }()

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSEvent.isMouseCoalescingEnabled = false
        NSApp.mainMenu = menu()
        theme(UserDefaults.standard.string(forKey: "appearance") ?? "system")
        if window == nil { build() }
        window.center()
        window.setFrameAutosaveName("Doodle")
        window.makeKeyAndOrderFront(nil)
        root.layoutSubtreeIfNeeded()
        if note == nil {
            let last = UserDefaults.standard.string(forKey: "note").map { URL(fileURLWithPath: $0) }
            if let last, let drawing = NoteFile.read(last) { show(drawing, note: last) } else { openScratch(nil) }  // where you left off
        }
        window.makeFirstResponder(page)
        NSApp.activate()
        if UserDefaults.standard.bool(forKey: "phoneUsed") { server.start() }  // a page left open on the phone reconnects
    }

    // MARK: Drawings

    /// doodle://open?file=/path/to/Doodle.svg, from a note. doodle://library#addLibrary=..., from libraries.excalidraw.com.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            let link = URLComponents(url: url, resolvingAgainstBaseURL: false)
            if link?.host == "library", let hash = link?.percentEncodedFragment { page?.call("library", hash) }
            guard link?.host == "open", let path = link?.queryItems?.first(where: { $0.name == "file" })?.value else { continue }
            let file = URL(fileURLWithPath: path).standardizedFileURL
            disk.finish()
            guard let drawing = NoteFile.read(file) else { continue }
            show(drawing, note: file)
        }
    }

    @objc func openScratch(_ sender: Any?) {
        let old = try? String(contentsOf: Files.own.appendingPathComponent("page.json"), encoding: .utf8)  // from before Excalidraw
        disk.finish()
        show(NoteFile.read(Files.scratch) ?? old ?? "[]", note: nil)
    }

    private func show(_ drawing: String, note new: URL?) {
        if window == nil { build() }
        let same = note == new && new != nil
        note = new
        if saves { UserDefaults.standard.set(new?.path, forKey: "note") }
        window.title = new?.deletingPathExtension().lastPathComponent ?? "Doodle"
        window.titleVisibility = new == nil ? .hidden : .visible
        if !same {
            phoneView = nil
            page.call("open", (new ?? Files.scratch).path, drawing)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func build() {
        page = Page(remembers: saves)
        disk.failed = { [weak self] in if let window = self?.window { NSAlert(error: $0).beginSheetModal(for: window) } }
        disk.missing = { [weak self] in self?.page.call("again", $0.path) }
        catcher.page = page
        for view in [page, catcher, marks] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        window = NSWindow(contentRect: root.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Doodle"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 0.071, green: 0.071, blue: 0.071, alpha: 1) : .white }
        window.contentMinSize = NSSize(width: 480, height: 420)
        window.collectionBehavior = [.fullScreenPrimary]
        window.isReleasedWhenClosed = false
        window.contentView = root
        window.delegate = self
        let free = window.contentLayoutGuide as! NSLayoutGuide  // below the title bar
        NSLayoutConstraint.activate([page, catcher, marks].flatMap { (view: NSView) in [
            view.topAnchor.constraint(equalTo: free.topAnchor), view.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: root.leadingAnchor), view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ] })

        root.onLayout = { [weak self] in self?.updateMarks() }
        page.onMessage = { [weak self] in self?.pageSaid($0, $1) }
        page.onAppearance = { [weak self] in self?.tellPage() }
        marks.onDrag = { [weak self] dx, dy in
            guard let self, let v = phoneView else { return }
            phoneView = v.offsetBy(dx: dx / page.place.zoom, dy: dy / page.place.zoom)
            updateMarks()
            if let m = viewMessage() { server.send(m) }
        }
        catcher.onTouches = { [weak self] in self?.trackpad.touches($0) }
        trackpad.area = { [weak self] in
            guard let self else { return .zero }
            return page.convert(area(aspect: trackpad.aspect), to: nil)
        }
        trackpad.point = { [weak self] in self?.page.point($0, at: $1) }
        trackpad.onChange = { [weak self] in
            guard let self else { return }
            catcher.isHidden = !trackpad.active
            window.makeFirstResponder(page)
            tellPage()
            updateMarks()
        }
        pen.onReport = { [weak self] in self?.penSaid($0) }
        hasTablet = saves && (UserDefaults.standard.bool(forKey: "tabletUsed") || pen.pluggedIn)
        pen.onTake = { [weak self] in
            guard let self else { return }
            hasTablet = true
            if saves { UserDefaults.standard.set(true, forKey: "tabletUsed") }
            updateMarks()
        }
        if saves { pen.silenceKeys() }
        server.onChange = { [weak self] in self?.phoneChanged() }
        server.onMessage = { [weak self] in self?.phoneSaid($0) }
        tellPage()
    }

    private func pageSaid(_ name: String, _ m: [String: Any]) {
        switch name {
        case "save":
            if saves, let path = m["path"] as? String, let text = m["text"] as? String { disk.put(text, to: URL(fileURLWithPath: path)) }
        case "parts":
            if saves, let path = m["path"] as? String { disk.give(m, of: URL(fileURLWithPath: path)) }
        case "lines":
            if saves, let path = m["path"] as? String { disk.put(m, to: URL(fileURLWithPath: path)) }
        case "library":
            guard saves, let text = m["text"] as? String else { return }
            try? FileManager.default.createDirectory(at: Files.own, withIntermediateDirectories: true)
            try? text.write(to: Files.own.appendingPathComponent("library.json"), atomically: true, encoding: .utf8)
        case "read":
            let lines = m["lines"] as? [Reader.Line] ?? []
            Task { @MainActor in page.call("answer", m["id"] ?? "", await Reader.read(lines)) }
        case "choose":
            let asks = (m["asks"] as? [[String: Any]] ?? []).map { ($0["line"] as? String ?? "", $0["options"] as? [String] ?? []) }
            Task { @MainActor in page.call("answer", m["id"] ?? "", await Reader.choose(asks).map { $0 ?? "" }) }
        case "view": updateMarks()
        case "trackpad": toggleTrackpad()
        case "code":
            let r = CGRect(x: m["x"] as? Double ?? 0, y: m["y"] as? Double ?? 0, width: m["w"] as? Double ?? 1, height: m["h"] as? Double ?? 1)
            server.start()
            phoneChanged()
            code.isShown ? code.close() : code.show(relativeTo: r, of: page, preferredEdge: .maxY)
        case "theme":
            guard let choice = m["choice"] as? String else { return }
            if saves { UserDefaults.standard.set(choice, forKey: "appearance") }
            theme(choice)
            tellPage()
        case "phone":
            guard var message = m["m"] as? [String: Any] else { return }
            if message["t"] as? String == "scene" {
                if phoneView == nil { phoneView = onPage(area(aspect: phoneAspect)) }
                message["view"] = viewMessage()
                updateMarks()
            }
            server.send(message)
        default: break
        }
    }

    private func theme(_ choice: String) {
        NSApp.appearance = ["light": NSAppearance(named: .aqua), "dark": NSAppearance(named: .darkAqua)][choice] ?? nil
    }

    private func tellPage() {
        let dark = page.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        page.call("status", ["theme": dark ? "dark" : "light", "choice": UserDefaults.standard.string(forKey: "appearance") ?? "system",
                             "trackpad": trackpad.active, "phone": server.connected, "lag": state.lag ?? ""] as [String: Any])
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func windowDidResignKey(_ notification: Notification) { trackpad.stop() }

    /// The last stroke is saved before the app goes. A page that does not answer cannot hold it open.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        trackpad.stop()
        pen.stop()
        guard page?.ready == true else { return .terminateNow }
        var answered = false
        let go = {
            if !answered {
                self.disk.finish()
                sender.reply(toApplicationShouldTerminate: true)
            }
            answered = true
        }
        page.call("flush") { _ in go() }
        RunLoop.main.add(Timer(timeInterval: 4, repeats: false) { _ in go() }, forMode: .common)
        return .terminateLater
    }

    func toggleTrackpad() {
        if trackpad.active { return trackpad.stop() }
        NSApp.activate()  // esc must reach this window, since the pointer is held
        window.makeKeyAndOrderFront(nil)
        trackpad.start(holding: window)
    }

    // MARK: Pen tablet: the tablet is this window while Doodle is in front, and the whole screen otherwise

    func applicationDidBecomeActive(_ notification: Notification) { holdPen() }
    func applicationDidResignActive(_ notification: Notification) {
        holdPen()
        page?.call("flush") { [disk] _ in disk.soon() }  // a note shows what was just drawn as soon as he turns to it
    }
    func windowDidMiniaturize(_ notification: Notification) { holdPen() }
    func windowDidDeminiaturize(_ notification: Notification) { holdPen() }
    func windowWillBeginSheet(_ notification: Notification) { pen.stop() }
    func windowDidEndSheet(_ notification: Notification) { holdPen() }

    /// A pen press that brought Doodle to the front is macOS's until it lifts. Taken halfway, its lift would never come, and the
    /// page, still waiting for it, would take no keys.
    private func holdPen() {
        guard NSApp.isActive, saves, window != nil, !window.isMiniaturized, window.attachedSheet == nil else { return pen.stop() }
        takePen()
    }

    func takePen() {
        later?.invalidate()
        later = nil
        guard NSEvent.pressedMouseButtons & 1 != 0 else { return startPen() }
        later = Timer(timeInterval: 0.02, repeats: false) { [weak self] _ in self?.retakePen() }
        RunLoop.main.add(later!, forMode: .common)
    }
    private var later: Timer?
    lazy var retakePen: () -> Void = { [weak self] in self?.holdPen() }  // he may have left meanwhile
    lazy var startPen: () -> Void = { [weak self] in self?.pen.start() }

    private enum PenTarget { case page, control(NSWindow) }

    /// The part of the page the tablet covers, in the page's view: the largest area of the tablet's shape that fits, in the
    /// middle. So all of the tablet draws and circles stay round.
    var penArea: CGRect {
        let b = page.bounds, w = min(b.width, b.height * pen.aspect), h = w / pen.aspect
        return CGRect(x: b.midX - w / 2, y: b.midY - h / 2, width: w, height: h)
    }

    /// Where a spot on the tablet lands in the page's view. The last point stays inside, where clicks still count.
    func penPoint(_ at: CGPoint) -> CGPoint {
        let a = penArea
        return CGPoint(x: min(a.minX + at.x * a.width, a.maxX - 1), y: min(a.minY + at.y * a.height, a.maxY - 1))
    }

    func penSaid(_ report: PenTablet.Report?) {
        let near = report != nil && !trackpad.active
        if near != penNear {
            penNear = near
            updateMarks()
        }
        guard let report, near else { return penUp(at: nil) }
        let inWindow = page.convert(penPoint(report.at), to: nil), screen = window.convertPoint(toScreen: inWindow)
        // macOS answers a move of the pointer when its window server comes to it: of the time the app spent on the pen, three
        // quarters was that wait. So once a frame, and when the pen touches or lifts, not at every one of its reports.
        let now = ProcessInfo.processInfo.systemUptime, turned = report.tip != (penDown != nil)
        if NSApp.isActive, turned || now - pointed > 0.008 { pointed = now; CGWarpMouseCursorPosition(CGPoint(x: screen.x, y: NSScreen.screens[0].frame.maxY - screen.y)) }
        switch (penDown, report.tip) {
        case (nil, false): page.point(.hover, at: inWindow)
        case (nil, true):
            // A popover, such as the phone's code, is a window of its own above this one.
            let over = NSApp.window(withWindowNumber: NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0)) ?? window!
            penDown = over == window ? .page : .control(over)
            if over == window {
                if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }  // as a click would: the pen goes past the window, and keys go to the key one
                page.point(.hover, at: inWindow)
                page.point(.down, at: inWindow)
            } else { click(.leftMouseDown, in: over, at: screen) }
        case (.page, true): page.point(.move, at: inWindow)
        case (.control(let over), true): click(.leftMouseDragged, in: over, at: screen)
        case (_, false): penUp(at: screen)
        }
        penLast = inWindow
    }

    private var penLast = CGPoint.zero

    private func penUp(at screen: CGPoint?) {
        switch penDown {
        case .page: page.point(.up, at: screen.map { window.convertPoint(fromScreen: $0) } ?? penLast)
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

    // MARK: Where the trackpad or phone lands on the page

    /// The largest area of this shape that is clear of the tools, in the page's view.
    func area(aspect: CGFloat) -> CGRect {
        let free = CGRect(x: 28, y: 76, width: max(page.bounds.width - 56, 50), height: max(page.bounds.height - 152, 50))
        let w = min(free.width, free.height * aspect), h = w / aspect
        return CGRect(x: free.midX - w / 2, y: free.midY - h / 2, width: w, height: h)
    }

    private func onPage(_ r: CGRect) -> CGRect { page.place.onPage(r) }

    private func updateMarks() {
        func onMarks(_ r: CGRect) -> CGRect { marks.convert(r, from: page) }
        marks.showFinger(at: finger.map { onMarks(page.place.inView(CGRect(origin: $0.at, size: .zero))).origin }, finger?.1 ?? .aiming)
        if trackpad.active {
            marks.show(onMarks(area(aspect: trackpad.aspect)))
        } else if !penNear, server.connected, let v = phoneView {
            marks.show(onMarks(page.place.inView(v)), movable: true)
        } else if penNear || hasTablet {
            marks.show(onMarks(penArea).insetBy(dx: 6, dy: 6))
        } else {
            marks.show(nil)
        }
    }

    // MARK: Phone

    private func phoneChanged() {
        if server.connected, !state.connected {
            code.close()
            if saves { UserDefaults.standard.set(true, forKey: "phoneUsed") }
        }
        state.connected = server.connected
        state.url = server.url
        state.failure = server.failure
        if !server.connected {
            state.lag = nil
            finger = nil
        }
        tellPage()
        updateMarks()
    }

    private func phoneSaid(_ m: [String: Any]) {
        let p = (m["p"] as? [NSNumber])?.map(\.doubleValue) ?? []
        func number(_ key: String) -> Double? { (m[key] as? NSNumber)?.doubleValue }
        func show(_ how: FrameMarks.Finger, _ at: ArraySlice<Double>) {
            guard at.count >= 2 else { return }
            finger = (CGPoint(x: at[at.startIndex], y: at[at.startIndex + 1]), how)
            updateMarks()
        }
        switch m["t"] as? String {
        case "hello":
            if let a = number("aspect"), a.isFinite { phoneAspect = min(max(a, 0.2), 5) }
            if number("w") == nil || !readView(number) { phoneView = phoneView ?? onPage(area(aspect: phoneAspect)) }
            page.call("scene", server.version)
            server.send(["t": "hosts", "hosts": PhoneServer.addresses])
        case "size": page.call("scene", server.version)  // an older page: any message with a version makes it reload
        case "view":
            guard readView(number) else { return }
            updateMarks()
        case "aim": show(.aiming, p[...])
        case "lift": show(.lifted, p[...])
        case "begin" where p.count == 3:
            show(.drawing, p[...])
            page.call("heard", m)
        case "move" where p.count % 3 == 0:
            let ahead = (m["q"] as? [NSNumber])?.map(\.doubleValue) ?? []
            show(.drawing, ahead.count == 3 ? ahead[...] : p.suffix(3))
            page.call("heard", m)
        case "erase", "end", "cancel", "ink", "width", "undo": page.call("heard", m)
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

    // MARK: Menu

    @objc func undo(_ sender: Any?) { page.call("undo") }
    @objc func redo(_ sender: Any?) { page.call("redo") }
    @objc func clear(_ sender: Any?) { page.call("clear") }
    @objc func export(_ sender: Any?) { page.call("exportImage") }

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
        add("File", [("Scratch Page", #selector(openScratch), "n", .command, self),
                     ("Export Image…", #selector(export), "s", .command, self),
                     ("Close", #selector(NSWindow.performClose(_:)), "w", .command, nil)])
        add("Edit", [("Undo", #selector(undo), "z", .command, self), ("Redo", #selector(redo), "z", [.command, .shift], self),
                     ("Cut", #selector(NSText.cut(_:)), "x", .command, nil), ("Copy", #selector(NSText.copy(_:)), "c", .command, nil),
                     ("Paste", #selector(NSText.paste(_:)), "v", .command, nil), ("Select All", #selector(NSText.selectAll(_:)), "a", .command, nil),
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
