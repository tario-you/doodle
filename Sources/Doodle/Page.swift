import AppKit
import WebKit

/// The page: the Excalidraw editor in a web view, from the app's own files. Nothing is loaded from the network.
/// The app calls `window.doodle` in it (web/page.jsx), and it answers through `onMessage`.
final class Page: WKWebView {
    /// Where the page's coordinates are in this view.
    struct Place: Equatable {
        var x = 0.0, y = 0.0, zoom = 1.0
        func onPage(_ r: CGRect) -> CGRect { CGRect(x: r.minX / zoom - x, y: r.minY / zoom - y, width: r.width / zoom, height: r.height / zoom) }
        func inView(_ r: CGRect) -> CGRect { CGRect(x: (r.minX + x) * zoom, y: (r.minY + y) * zoom, width: r.width * zoom, height: r.height * zoom) }
    }

    var onMessage: (String, [String: Any]) -> Void = { _, _ in }
    var onAppearance: () -> Void = {}
    var place = Place()
    private(set) var ready = false
    private var waiting: [() -> Void] = []
    private let guide = Guide()

    init(remembers: Bool) {
        let setup = WKWebViewConfiguration()
        setup.setURLSchemeHandler(guide, forURLScheme: "doodle-page")
        setup.websiteDataStore = remembers ? .default() : .nonPersistent()
        setup.preferences.isElementFullscreenEnabled = true
        Self.drawAtFullSpeed(setup.preferences)
        super.init(frame: .zero, configuration: setup)
        guide.page = self
        setup.userContentController.add(guide, name: "doodle")
        navigationDelegate = guide
        uiDelegate = guide
        setValue(false, forKey: "drawsBackground")  // the window's paper shows until the page does
        load(URLRequest(url: URL(string: "doodle-page://app/index.html")!))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearance()
    }

    /// Web pages are held to about 60 frames a second on a 120 Hz screen. Ink should not be. A no-op if macOS drops the setting.
    private static func drawAtFullSpeed(_ preferences: WKPreferences) {
        let list = NSSelectorFromString("_features"), set = NSSelectorFromString("_setEnabled:forFeature:")
        guard WKPreferences.responds(to: list), preferences.responds(to: set),
              let features = WKPreferences.perform(list)?.takeUnretainedValue() as? [NSObject],
              let feature = features.first(where: { $0.value(forKey: "key") as? String == "PreferPageRenderingUpdatesNear60FPSEnabled" }) else { return }
        typealias Setter = @convention(c) (NSObject, Selector, Bool, NSObject) -> Void
        unsafeBitCast(preferences.method(for: set), to: Setter.self)(preferences, set, false, feature)
    }

    /// Calls window.doodle[name](...), once the page is ready.
    func call(_ name: String, _ arguments: Any..., then: @escaping (Any?) -> Void = { _ in }) {
        guard ready else { return waiting.append { [weak self] in self?.send(name, arguments, then) } }
        send(name, arguments, then)
    }

    private func send(_ name: String, _ arguments: [Any], _ then: @escaping (Any?) -> Void) {
        callAsyncJavaScript("return await window.doodle[name](...list)", arguments: ["name": name, "list": arguments], in: nil, in: .page) { result in
            if case .failure(let error) = result { NSLog("Doodle page, %@: %@", name, "\(error)") }
            then(try? result.get())
        }
    }

    fileprivate func said(_ name: String, _ message: [String: Any]) {
        if name == "view" { place = Place(x: message["x"] as? Double ?? 0, y: message["y"] as? Double ?? 0, zoom: message["zoom"] as? Double ?? 1) }
        if name == "ready" {
            ready = true
            waiting.forEach { $0() }
            waiting = []
        }
        onMessage(name, message)
    }

    // MARK: Zoom, with Control or Command and a wheel or two fingers, or by a pinch. The page's own way redraws every line each step.

    private var zooming = false  // the fingers on the trackpad came down with the key held

    override func scrollWheel(with event: NSEvent) {
        let key = !event.modifierFlags.isDisjoint(with: [.control, .command]) && !event.modifierFlags.contains(.shift), by = event.scrollingDeltaY
        guard event.hasPreciseScrollingDeltas else {
            // A slow click of a wheel says a tenth of a line and a quick one several, but each should be felt.
            return key ? zoom("wheel", by == 0 ? 0 : (by < 0 ? -1 : 1) * (0.09 + 0.04 * min(abs(by), 3)), event) : super.scrollWheel(with: event)
        }
        if event.momentumPhase == [] { zooming = key }
        guard zooming else { return super.scrollWheel(with: event) }
        if event.momentumPhase == [] { zoom("fingers", by * 0.004, event) }  // it stops when the fingers lift
    }

    override func magnify(with event: NSEvent) { zoom("pinch", log(max(0.2, 1 + event.magnification)), event) }

    private func zoom(_ kind: String, _ by: Double, _ event: NSEvent) {
        guard ready, by != 0 else { return }
        let at = convert(event.locationInWindow, from: nil)
        send("zoom", [kind, by, at.x, at.y]) { _ in }
    }

    // MARK: A pen or finger as the page's pointer

    enum Phase { case hover, down, move, up }
    private var taps = (count: 0, time: 0.0, at: CGPoint.zero)
    var modifiers: () -> NSEvent.ModifierFlags = { NSEvent.modifierFlags }  // shift for straight lines, and so on

    /// Straight to the page, as the mouse would do it, at a point in the window. Every tool, button and menu in it works.
    func point(_ phase: Phase, at p: CGPoint) {
        guard let window else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if phase == .down {
            let again = now - taps.time < NSEvent.doubleClickInterval && hypot(p.x - taps.at.x, p.y - taps.at.y) < 8
            taps = (again ? taps.count + 1 : 1, now, p)
        }
        let type: NSEvent.EventType = switch phase { case .hover: .mouseMoved; case .down: .leftMouseDown; case .move: .leftMouseDragged; case .up: .leftMouseUp }
        guard let event = NSEvent.mouseEvent(with: type, location: p, modifierFlags: modifiers(), timestamp: now, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: phase == .hover ? 0 : max(taps.count, 1), pressure: phase == .up || phase == .hover ? 0 : 1) else { return }
        switch phase {
        case .hover: mouseMoved(with: event)
        case .down:
            if window.firstResponder !== self { window.makeFirstResponder(self) }
            mouseDown(with: event)
        case .move: mouseDragged(with: event)
        case .up: mouseUp(with: event)
        }
    }
}

/// Serves the page's files and stands in for a browser: file dialogs, downloads, alerts and links.
private final class Guide: NSObject, WKURLSchemeHandler, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    weak var page: Page?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let name = body["t"] as? String else { return }
        page?.said(name, body)
    }

    // MARK: Files

    private static let types = ["html": "text/html", "js": "text/javascript", "css": "text/css", "woff2": "font/woff2", "json": "application/json", "wasm": "application/wasm"]

    func webView(_ view: WKWebView, start task: any WKURLSchemeTask) {
        let url = task.request.url!, root = url.path == "/library.json" ? Files.own : Files.page
        let file = root.appendingPathComponent(url.path).standardizedFileURL
        let data = file.path.hasPrefix(root.standardizedFileURL.path + "/") ? try? Data(contentsOf: file) : nil
        let head = ["Content-Type": Self.types[file.pathExtension] ?? "application/octet-stream", "Content-Length": "\(data?.count ?? 0)"]
        task.didReceive(HTTPURLResponse(url: url, statusCode: data == nil ? 404 : 200, httpVersion: "HTTP/1.1", headerFields: head)!)
        task.didReceive(data ?? Data())
        task.didFinish()
    }

    func webView(_ view: WKWebView, stop task: any WKURLSchemeTask) {}

    // MARK: Links open in the browser; a download asks where to go

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        if action.shouldPerformDownload { return decisionHandler(.download) }
        guard let url = action.request.url, action.targetFrame?.isMainFrame != false, url.scheme != "doodle-page", url.scheme != "about" else { return decisionHandler(.allow) }
        if url.scheme == "blob" { return decisionHandler(.download) }
        decisionHandler(.cancel)
        openLink(url)
    }

    func webView(_ view: WKWebView, createWebViewWith setup: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { openLink(url) }
        return nil
    }

    private func openLink(_ url: URL) {
        if ["http", "https", "mailto", "obsidian"].contains(url.scheme) { NSWorkspace.shared.open(url) }
    }

    func webView(_ view: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename name: String, completionHandler: @escaping @MainActor (URL?) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.isExtensionHidden = false
        guard let window = page?.window else { return completionHandler(nil) }
        panel.beginSheetModal(for: window) { answer in
            guard answer == .OK, let url = panel.url else { return completionHandler(nil) }
            try? FileManager.default.removeItem(at: url)  // the panel has asked about replacing it; WebKit refuses to
            completionHandler(url)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) { NSLog("Doodle export: %@", "\(error)") }

    // MARK: Dialogs

    func webView(_ view: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        guard let window = page?.window else { return completionHandler(nil) }
        panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }

    func webView(_ view: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
        ask(message, cancel: false) { _ in completionHandler() }
    }

    func webView(_ view: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
        ask(message, cancel: true, completionHandler)
    }

    private func ask(_ message: String, cancel: Bool, _ done: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        if cancel { alert.addButton(withTitle: "Cancel") }
        guard let window = page?.window else { return done(false) }
        alert.beginSheetModal(for: window) { done($0 == .alertFirstButtonReturn) }
    }
}
