import AppKit
import WebKit
import XCTest
@testable import Doodle

nonisolated(unsafe) private var mouseButtons = 0

private final class AskedWindow: NSWindow {
    nonisolated(unsafe) static var asked = 0
    override func makeKeyAndOrderFront(_ sender: Any?) { Self.asked += 1 }
}

/// The real page in a window nobody sees, driven as the tablet, trackpad, phone and keyboard drive it.
final class DoodleTests: XCTestCase {
    private static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..").standardizedFileURL
    private var app: Doodle!
    private var folder: URL!
    private let pad = CGSize(width: 453, height: 283)

    override func setUpWithError() throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Files.resources = Self.repo.appendingPathComponent("Resources")
        Files.page = Self.repo.appendingPathComponent(".build/page")
        Files.own = folder.appendingPathComponent("own")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: Files.page.path), "node web/build.mjs first")
        app = Doodle()
        app.saves = false
        app.build()
        app.page.modifiers = { [] }
        Self.ownMouse
        size(1120, 760)
        app.window.alphaValue = 0
        app.page.setValue(false, forKey: "windowOcclusionDetectionEnabled")  // a page nobody sees is given no frames
        app.window.ignoresMouseEvents = true
        app.window.orderFrontRegardless()
        XCTAssertTrue(wait(20) { self.app.page.ready })
    }

    /// The page asks the Mac which mouse buttons are down. Here it is told, so clicks made while the tests run stay out of them.
    private static let ownMouse: Void = {
        let answer: @convention(block) (AnyObject) -> Int = { _ in mouseButtons }
        method_setImplementation(class_getClassMethod(NSEvent.self, NSSelectorFromString("pressedMouseButtons"))!, imp_implementationWithBlock(answer))
    }()

    override func tearDown() {
        app?.window.orderOut(nil)
        try? FileManager.default.removeItem(at: folder)
    }

    private func size(_ w: CGFloat, _ h: CGFloat) {
        app.window.setContentSize(NSSize(width: w, height: h))
        app.root.layoutSubtreeIfNeeded()
    }

    @discardableResult
    private func wait(_ seconds: Double = 5, until done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if done() { return true }; RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        return done()
    }

    /// Runs script in the page, or in another one, and gives back what it returns.
    @discardableResult
    private func js(_ script: String, in view: WKWebView? = nil) -> Any? {
        var answer: Any??
        (view ?? app.page).callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) {
            if case .failure(let e) = $0 { XCTFail("\(e)") }
            answer = .some(try? $0.get())
        }
        wait(10) { answer != nil }
        return (answer ?? nil).flatMap { $0 is NSNull ? nil : $0 }  // null in the page is nil here
    }

    private func settle(_ seconds: Double = 0.15) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        js("return await new Promise(r => setTimeout(r, 0))")
    }

    private func open(_ drawing: String = "[]", _ path: String = "x.svg") {
        var opened = false
        app.page.call("open", path, drawing, app.page.bounds.width, app.page.bounds.height) { _ in opened = true }
        XCTAssertTrue(wait(10) { opened })
        settle()
    }

    private var kinds: [String] { js("return excalidraw.getSceneElements().map(e => e.type)") as? [String] ?? [] }
    private func one(_ expression: String) -> Any? { js("const all = excalidraw.getSceneElements(), e = all[all.length - 1], s = excalidraw.getAppState(); return \(expression)") }

    private var away = true  // the pen is off the tablet, so the next report starts from the pointer
    private func lift() { app.pen.onReport(nil); away = true }
    /// Where the tests put the pointer before the pen lands, so a spot on the tablet is the same one in the middle of the page.
    private func spot(_ x: Double, _ y: Double) -> CGPoint {
        let b = app.page.bounds, a = app.penReach
        return CGPoint(x: min(b.midX + (x - 0.5) * a.width, b.maxX - 1), y: min(b.midY + (y - 0.5) * a.height, b.maxY - 1))
    }

    /// Reports as the Huion H640P sends them: 32,000 by 20,000 across 160 by 100 mm.
    private func pen(_ x: Double, _ y: Double, _ switches: UInt8 = 0xC1, _ pressure: Int = 4000) {
        if away { let p = spot(x, y); app.pointer = { [app] in app!.window.convertPoint(toScreen: app!.page.convert(p, to: nil)) } }
        away = false
        let words: [UInt8] = [Int(x * 32_000), Int(y * 20_000), pressure].flatMap { (v: Int) -> [UInt8] in [UInt8(v & 255), UInt8(v >> 8)] }
        let b: [UInt8] = [10, switches] + words + [0, 0]
        app.pen.onReport(b.withUnsafeBufferPointer { PenTablet.Report($0, max: CGSize(width: 32_000, height: 20_000)) })
        RunLoop.main.run(until: Date().addingTimeInterval(0.004))  // as often as the tablet does
    }

    private func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, steps: Int = 20) {
        pen(x0, y0, 0xC0, 0)
        for i in 0...steps { let t = Double(i) / Double(steps); pen(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t) }
        pen(x1, y1, 0xC0, 0)
        settle()
    }

    private func picture(_ name: String) throws {
        guard let out = ProcessInfo.processInfo.environment["DOODLE_SHOTS"] else { return }
        var image: NSImage?, done = false
        app.page.takeSnapshot(with: nil) { i, _ in image = i; done = true }
        wait(5) { done }
        let data = try XCTUnwrap(image?.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: out).appendingPathComponent(name + ".png"))
    }

    /// Handwriting on a page that is already full: 1,200 pen lines of 50 points, each save 6 MB.
    /// Between two words the pen is up for less than the time a save took, and every line after the first began late.
    func testWritingOnAFullDrawingNeverWaits() throws {
        func curl(_ x: Double, _ y: Double, _ n: Int) -> String {
            let p = (0..<50).map { i -> String in let t = Double(i) / 50; return String(format: "%.2f,%.2f,0.5", x + 30 * t + 9 * sin(Double(i + n) / 4), y + 9 * cos(Double(i * 2 + n) / 5)) }
            return "{\"ink\":\"black\",\"width\":1.2,\"hasPressure\":false,\"points\":[\(p.joined(separator: ","))]}"
        }
        let full = "[" + (0..<1200).map { curl(Double($0 % 40) * 45, Double($0 / 40) * 30, $0) }.joined(separator: ",") + "]"
        let file = folder.appendingPathComponent("full.svg")
        try "<svg xmlns=\"http://www.w3.org/2000/svg\"><metadata id=\"doodle\">{\"elements\":[]}</metadata></svg>".write(to: file, atomically: true, encoding: .utf8)
        app.saves = true
        defer { app.saves = false }
        open(full, file.path)
        var given = false
        app.page.call("flush") { _ in given = true }  // the lines of a drawing just opened are with the Mac once the pen has rested
        XCTAssertTrue(wait(20) { given })
        settle(0.5)
        js("window.gaps = []; let last = 0; const f = t => { if (last) gaps.push(t - last); last = t; window.going = requestAnimationFrame(f) }; going = requestAnimationFrame(f)")
        var late: [Double] = []  // how long the app kept one report of the pen, and what was waiting behind it
        func report(_ x: Double, _ y: Double, _ switches: UInt8) {
            let start = ProcessInfo.processInfo.systemUptime
            pen(x, y, switches)
            late.append((ProcessInfo.processInfo.systemUptime - start) * 1000 - 4)
        }
        for word in 0..<12 {
            let x = 0.3 + Double(word % 6) * 0.06, y = 0.4 + Double(word / 6) * 0.1
            report(x, y, 0xC0)
            for i in 0..<60 { report(x + Double(i) * 0.0006, y + 0.02 * sin(Double(i) / 4), 0xC1) }
            for _ in 0..<110 { report(x + 0.04, y, 0xC0) }  // the pen is up for 0.44 s
        }
        let gaps = (js("cancelAnimationFrame(going); return gaps") as? [Double] ?? []).sorted(), sorted = late.sorted()
        func at(_ a: [Double], _ p: Double) -> Double { a.isEmpty ? 0 : a[min(a.count - 1, Int(Double(a.count) * p))] }
        print(String(format: "FULL pen reports %d: late 99%% %.1f, worst %.1f ms, over 16 ms: %d | page frames %d: 99%% %.1f, worst %.1f ms, over 34 ms: %d",
                     late.count, at(sorted, 0.99), sorted.last ?? 0, late.filter { $0 > 16 }.count, gaps.count, at(gaps, 0.99), gaps.last ?? 0, gaps.filter { $0 > 34 }.count))
        var done = false
        app.page.call("flush") { _ in done = true }
        wait(20) { done }
        XCTAssertTrue(wait(20) { (try? String(contentsOf: file, encoding: .utf8))?.components(separatedBy: "\"type\":\"freedraw\"").count == 1213 }, "every line is in the file")
    }

    /// He opens a full drawing, draws at once and quits. The app gives the page four seconds.
    func testALineDrawnAtOnceIsSavedBeforeTheAppGoes() throws {
        let line0 = (0..<50).map { "\($0),\($0 % 7),0.5" }.joined(separator: ",")
        let full = "[" + (0..<1200).map { _ in "{\"ink\":\"black\",\"width\":1.2,\"hasPressure\":false,\"points\":[\(line0)]}" }.joined(separator: ",") + "]"
        let file = folder.appendingPathComponent("once.svg")
        try "<svg xmlns=\"http://www.w3.org/2000/svg\"><metadata id=\"doodle\">{\"elements\":[]}</metadata></svg>".write(to: file, atomically: true, encoding: .utf8)
        app.saves = true
        defer { app.saves = false }
        func count() -> Int { ((try? String(contentsOf: file, encoding: .utf8)) ?? "").components(separatedBy: "\"type\":\"freedraw\"").count - 1 }
        open(full, file.path)
        line(0.3, 0.3, 0.6, 0.6)
        var done = false
        let start = Date()
        app.page.call("flush") { _ in done = true }
        XCTAssertTrue(wait(20) { done })
        app.disk.finish()
        print("ONCE seconds to leave", Date().timeIntervalSince(start))
        XCTAssertLessThan(Date().timeIntervalSince(start), 4)
        XCTAssertEqual(count(), 1201)
        // The Mac has lost its lines: the file is never written short, the page sends it whole.
        app.disk.give(["fresh": true, "parts": [String: [String]]()], of: file)
        line(0.3, 0.6, 0.6, 0.3)
        XCTAssertTrue(wait(20) { self.app.disk.finish(); return count() != 1201 })
        XCTAssertEqual(count(), 1202)
    }

    /// The file is put together from pieces. It must look as the editor's own picture of the whole does, and open as it was.
    func testADrawingInPiecesLooksTheSame() throws {
        let file = folder.appendingPathComponent("pieces.svg")
        try "<svg xmlns=\"http://www.w3.org/2000/svg\"><metadata id=\"doodle\">{\"elements\":[]}</metadata></svg>".write(to: file, atomically: true, encoding: .utf8)
        app.saves = true
        defer { app.saves = false }
        // A typed text among them, with what XML cannot hold as it is.
        open(##"{"elements":[{"type":"text","id":"t","text":"b2b & <ai>\u00a0saas","originalText":"b2b & <ai>\u00a0saas","x":300,"y":300,"width":300,"height":50,"fontSize":40,"fontFamily":6,"lineHeight":1.25,"strokeColor":"#1e1e1e"}]}"##, file.path)
        for (i, color) in ["1", "2", "3", "4"].enumerated() { type(color); line(0.3 + Double(i) * 0.1, 0.3, 0.35 + Double(i) * 0.1, 0.7) }
        func saved(_ count: Int) -> String {
            var done = false
            app.page.call("flush") { _ in done = true }
            wait(10) { done }
            app.disk.finish()
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            XCTAssertEqual(text.components(separatedBy: "\"type\":\"freedraw\"").count - 1, count)
            XCTAssertNoThrow(try XMLDocument(xmlString: text))
            return text
        }
        XCTAssertEqual(saved(4).components(separatedBy: "<path").count - 1, 4)
        line(0.2, 0.2, 0.7, 0.25)  // above and left of all the others, so the picture's corner moves
        js("const e = excalidraw.getSceneElements(); excalidraw.updateScene({ elements: e.map((x, i) => i === 1 ? { ...x, isDeleted: true, version: x.version + 1 } : x) })")
        app.page.onMessage = { [said = app.page.onMessage] in if $0 == "save" { XCTFail("saved whole") }; said($0, $1) }
        let pieces = saved(4), whole = try XCTUnwrap(js("return await doodle.whole()") as? String)
        func pixels(_ svg: String) throws -> [UInt8] {
            let image = try XCTUnwrap(NSImage(data: Data(svg.utf8))), w = 600, h = 400
            var bytes = [UInt8](repeating: 255, count: w * h * 4)
            try bytes.withUnsafeMutableBytes { b in
                let c = try XCTUnwrap(CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
                image.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
                NSGraphicsContext.restoreGraphicsState()
            }
            return bytes
        }
        let a = try pixels(pieces), b = try pixels(whole), off = zip(a, b).filter { abs(Int($0) - Int($1)) > 40 }.count
        print("PIECES bytes", pieces.utf8.count, "whole", whole.utf8.count, "| of", a.count, "values more than 40 apart:", off, "| drawn on:", a.filter { $0 < 200 }.count)
        XCTAssertGreaterThan(a.filter { $0 < 200 }.count, 1000)
        XCTAssertLessThan(off, 40)
        open(try XCTUnwrap(NoteFile.read(file)), "again.svg")
        XCTAssertEqual(kinds.count, 5)
    }

    /// A curl drawn in a third of a second, as handwriting is.
    func testThePenKeepsEveryPointAndOneWidth() {
        open()
        let curl = (0...60).map { i -> (Double, Double) in let a = Double(i) / 6; return (0.45 + 0.02 * cos(a) + Double(i) * 0.0005, 0.6 + 0.02 * sin(a)) }
        pen(curl[0].0, curl[0].1, 0xC0, 0)
        for (i, p) in curl.enumerated() { pen(p.0, p.1, 0xC1, 200 + i * 130) }  // pressed harder as it goes
        pen(curl[60].0, curl[60].1, 0xC0, 0)
        settle()
        XCTAssertEqual(kinds, ["freedraw"])
        XCTAssertGreaterThanOrEqual(one("e.points.length") as? Int ?? 0, 60)
        XCTAssertEqual(one("e.strokeOptions.variability") as? String, "constant")
        XCTAssertEqual((one("e.strokeWidth * 2.8") as? Double) ?? 0, 1.2, accuracy: 0.01)
        let worst = one("Math.max(...e.points.slice(1).map((p, i) => Math.hypot(p[0] - e.points[i][0], p[1] - e.points[i][1])))") as? Double ?? 99
        XCTAssertLessThan(worst, 5, "no straight cuts across the curl")
        for i in [0, 30, 60] {  // each where the tablet was touched
            let v = spot(curl[i].0, curl[i].1)
            let near = one("Math.min(...e.points.map(p => Math.hypot(p[0] + e.x - \(v.x), p[1] + e.y - \(v.y))))") as? Double ?? 99
            XCTAssertLessThan(near, 0.6)
        }
        js("doodle.undo()"); settle()
        XCTAssertEqual(kinds, [])
        js("doodle.redo()"); settle()
        XCTAssertGreaterThanOrEqual(one("e.points.length") as? Int ?? 0, 60)
    }

    /// The same place on the tablet, three times: each line starts at the pointer, in any window, at one scale both ways.
    func testThePenGoesOnFromThePointer() {
        for (w, h) in [(1120.0, 760.0), (600, 1131), (1500, 600)] {
            size(w, h)
            open()
            XCTAssertEqual(app.penReach.width / 160, app.penReach.height / 100, accuracy: 0.01)  // 10 mm is as long across as down
            let b = app.page.bounds
            for (i, at) in [CGPoint(x: 300, y: 250), CGPoint(x: b.maxX - 200, y: 250), CGPoint(x: 250, y: b.maxY - 200)].enumerated() {
                lift()
                away = false
                app.pointer = { [app] in app!.window.convertPoint(toScreen: app!.page.convert(at, to: nil)) }
                XCTAssertEqual(js("return document.elementFromPoint(\(at.x), \(at.y)).tagName") as? String, "CANVAS", "\(at) is under a panel in \(w) by \(h)")
                line(0.9, 0.9, 0.95, 0.9)
                XCTAssertEqual(kinds.count, i + 1)
                let s = one("[(e.x + s.scrollX) * s.zoom.value, (e.y + s.scrollY) * s.zoom.value, e.width * s.zoom.value]") as? [Double] ?? [0, 0, 0]
                XCTAssertEqual(s[0], at.x, accuracy: 2); XCTAssertEqual(s[1], at.y, accuracy: 2)
                XCTAssertEqual(s[2], app.penReach.width * 0.05, accuracy: 2)
            }
        }
    }

    func testThePenTurnsBackFromAnEdgeAtOnce() {
        open()
        lift()
        app.pointer = { [app] in app!.window.convertPoint(toScreen: app!.page.convert(CGPoint(x: 60, y: 400), to: nil)) }
        away = false
        pen(0.9, 0.5, 0xC0, 0); pen(0.5, 0.5, 0xC0, 0)  // far past the left edge
        line(0.6, 0.5, 0.65, 0.5)
        XCTAssertEqual(one("(e.x + s.scrollX) * s.zoom.value") as? Double ?? 0, app.penReach.width * 0.1, accuracy: 3)
    }

    func testEveryToolDrawsWithThePen() throws {
        size(600, 1131)
        open()
        for (key, kind) in [("r", "rectangle"), ("d", "diamond"), ("o", "ellipse"), ("a", "arrow"), ("l", "line"), ("b", "freedraw"), ("p", "freedraw"), ("f", "frame")] {
            type(key)
            line(0.3, 0.5, 0.5, 0.7)
            XCTAssertEqual(kinds, [kind], key)
            js("doodle.clear()"); settle()
        }
        for (tool, kind) in [("stickynote", "stickynote"), ("embeddable", "embeddable")] {
            js("excalidraw.setActiveTool({ type: '\(tool)' })"); settle()
            line(0.3, 0.5, 0.5, 0.7)
            print("TOOL", tool, kinds)
            js("document.activeElement?.blur()"); type("Escape"); js("doodle.clear()"); settle()
        }
        for tool in ["lasso", "laser", "hand", "autoshape", "bucketfill", "selection"] {
            js("excalidraw.setActiveTool({ type: '\(tool)' })"); settle()
            XCTAssertEqual(one("s.activeTool.type") as? String, tool)
        }
    }

    func testThePenPressesTheTools() throws {
        size(1120, 760)
        open()
        func tap(_ selector: String) {
            let c = js("const r = document.querySelector('\(selector)').getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]") as? [Double] ?? [0, 0]
            let b = app.page.bounds, a = app.penReach, x = 0.5 + (c[0] - b.midX) / a.width, y = 0.5 + (c[1] - b.midY) / a.height
            XCTAssertTrue((0...1).contains(x) && (0...1).contains(y), "\(selector) is out of the pen's reach")
            pen(x, y, 0xC0, 0); pen(x, y); pen(x, y); pen(x, y, 0xC0, 0)
            settle()
        }
        tap("[data-testid=toolbar-rectangle]")
        XCTAssertEqual(one("s.activeTool.type") as? String, "rectangle")
        tap("[data-testid=toolbar-eraser]")
        XCTAssertEqual(one("s.activeTool.type") as? String, "eraser")
        tap("[data-testid=main-menu-trigger]")
        XCTAssertNotNil(js("return document.querySelector('[data-testid=main-menu-trigger][aria-expanded=true], .dropdown-menu') && 1"))
        try picture("menu")
        XCTAssertEqual(kinds, [])  // and no ink under them
    }

    /// The key printed on each tool is the one that picks it, at every width of the toolbar.
    func testEveryToolShowsTheKeyThatPicksIt() throws {
        for w in [600.0, 900, 1120] {
            size(w, 1000)
            open()
            settle(0.3)
            let shown = js("""
                return [...document.querySelectorAll('.App-toolbar [data-testid^=toolbar-]')].map(e => {
                  const button = e.closest('.ToolIcon') ?? e, key = button.querySelector('.ToolIcon__keybinding')
                  return [e.dataset.testid.slice(8), key && getComputedStyle(key).display !== 'none' ? key.textContent : '']
                })
                """) as? [[String]] ?? []
            print("KEYS", Int(w), shown.map { $0.joined(separator: "=") })
            XCTAssertGreaterThanOrEqual(shown.count, 6)
            for tool in shown where tool[0] != "lock" && tool[0] != "straighten" {
                XCTAssertEqual(tool[1].count, 1, "\(tool[0]) shows no key at \(w)")
                js("excalidraw.setActiveTool({ type: 'laser' })"); settle(0.05)
                type(tool[1].lowercased())
                XCTAssertEqual(one("s.activeTool.type") as? String, tool[0], "\(tool[1]) at \(w)")
            }
            js("excalidraw.setActiveTool({ type: 'freedraw' })"); settle(0.2)
            try picture("keys-\(Int(w))")
        }
        size(600, 1000)
        for (name, open) in [("pen", "[data-testid=toolbar-freedraw]"), ("more", ".App-toolbar [data-testid=dropdown-menu-button], .App-toolbar__extra-tools-trigger")] {
            js("document.querySelector('\(open)')?.click()"); settle(0.4)
            try picture("keys-\(name)")
            type("Escape"); settle(0.2)
        }
        js("excalidraw.updateScene({ appState: { openDialog: { name: 'help' } } })"); settle(0.6)
        let help = js("return document.querySelector('.HelpDialog__island--tools').innerText") as? String ?? "1"
        XCTAssertNil(help.rangeOfCharacter(from: CharacterSet(charactersIn: "1234")), "1 to 4 are colours")
    }

    /// The key printed on each colour is the one that picks it, with the colours open or not.
    func testTheColoursShowTheirKeys() throws {
        app.window.appearance = NSAppearance(named: .darkAqua)
        let colours = ["1": "#1e1e1e", "2": "#e03131", "3": "#1971c2", "4": "#2f9e44"]
        for w in [728.0, 1400] {
            size(w, 885)
            open()
            type("b"); settle(0.3)
            XCTAssertEqual(js("return document.querySelector('[data-openpopup=elementStroke]')?.innerText.trim()") as? String, "S")
            for (key, colour) in colours { type(key); XCTAssertEqual(one("s.currentItemStrokeColor") as? String, colour) }
            type("2"); type("s"); settle(0.5)
            try picture("colours-\(Int(w))")
            let shown = js("return [...document.querySelectorAll('.color-picker-content--default:not(.shades) [data-testid^=color-], [data-testid^=color-top-pick-]')].map(b => [b.title, b.innerText.trim()]).filter(([, key]) => /\\d/.test(key))") as? [[String]] ?? []
            XCTAssertEqual(Set(shown.map { $0[1] }), Set(colours.keys))
            for swatch in shown {
                XCTAssertTrue(swatch[0].contains(colours[swatch[1]] ?? "?"), "\(swatch)")
                type(swatch[1])
                XCTAssertEqual(one("s.currentItemStrokeColor") as? String, colours[swatch[1]])
            }
            type("Escape"); settle(0.3)
            type("g"); settle(0.5)  // fills have no number keys
            let fills = js("return [...document.querySelectorAll('.color-picker-content--default:not(.shades) [data-testid^=color-]')].map(b => b.innerText.trim()).join('')") as? String
            XCTAssertEqual(fills, "qwertasdfgzxcvb")
            type("Escape"); settle(0.3)
        }
    }

    /// S opens the line colours and S closes them, whatever was picked in between, and never picks blue.
    func testSOpensAndClosesTheColours() {
        for w in [728.0, 1400] {
            size(w, 885)
            open()
            type("b"); type("2"); settle(0.3)
            let shown = { self.js("return !!document.querySelector('.color-picker-content')") as? Bool }
            for _ in 0..<2 {
                type("s"); settle(0.4)
                XCTAssertEqual(shown(), true, "\(w)")
                type("s"); settle(0.4)
                XCTAssertEqual(shown(), false, "\(w)")
                XCTAssertEqual(one("s.currentItemStrokeColor") as? String, "#e03131")
            }
            type("s"); settle(0.4); type("d"); settle(0.2)
            XCTAssertNotEqual(one("s.currentItemStrokeColor") as? String, "#e03131")
            type("s"); settle(0.4)
            XCTAssertEqual(shown(), false, "after picking a colour at \(w)")
            XCTAssertEqual(one("s.activeTool.type") as? String, "freedraw")
        }
    }

    func testThePensButtonsDoNothing() {
        open()
        type("r")
        for button in [UInt8(2), 4, 6] {
            for _ in 0..<10 { pen(0.2, 0.5, 0xC0 | button, 0) }
            pen(0.2, 0.5, 0xC0, 0)
            settle()
            XCTAssertEqual(one("s.activeTool.type") as? String, "rectangle")
        }
        XCTAssertEqual(kinds, [])
    }

    /// The pen, arrows and shapes come out equally wide, and no key changes that unseen.
    func testEverythingIsOneWidth() {
        open()
        for key in ["b", "a", "l", "r"] {
            type("["); type(key)
            line(0.4, 0.5, 0.6, 0.6)
            XCTAssertEqual((one("e.strokeWidth * (e.type === 'freedraw' ? 2.8 : 1)") as? Double) ?? 0, 1.2, accuracy: 0.01, key)
            type("Escape")
        }
    }

    /// Notes: what is drawn is in the file, and an old doodle opens as it was and is kept once before it is replaced.
    func testNotesKeepTheirDrawings() throws {
        app.saves = true
        defer { app.saves = false }
        let kept = UserDefaults.standard.string(forKey: "note")
        defer { UserDefaults.standard.set(kept, forKey: "note") }
        let file = folder.appendingPathComponent("Doodle.svg")
        let old = "<svg xmlns=\"http://www.w3.org/2000/svg\"><metadata id=\"doodle\">[{\"ink\":\"red\",\"width\":4,\"hasPressure\":true,\"points\":[10,10,0.5,90,40,0.5]},{\"ink\":\"black\",\"width\":1.2,\"hasPressure\":false,\"points\":[50,50,0.5]}]</metadata></svg>"
        try old.write(to: file, atomically: true, encoding: .utf8)
        app.application(NSApp, open: [URL(string: "doodle://open?file=" + file.path)!])
        XCTAssertTrue(wait { self.kinds == ["freedraw", "freedraw"] })
        XCTAssertEqual(js("const e = excalidraw.getSceneElements()[0]; return [e.x, e.y, e.x + e.points[1][0], e.y + e.points[1][1], Math.round(e.strokeWidth * 280) / 100]") as? [Double], [10, 10, 90, 40, 3])
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), old)  // opening changes nothing
        settle(0.6)
        type("r")
        line(0.7, 0.6, 0.8, 0.8)
        js("const e = excalidraw.getSceneElements(); excalidraw.updateScene({ elements: [...e, { ...e[2], id: 'x', type: 'text', text: '</metadata> & <b> 한글', originalText: '</metadata> & <b> 한글', fontSize: 20, fontFamily: 5, textAlign: 'left', verticalAlign: 'top', lineHeight: 1.25, containerId: null, autoResize: true }] })")
        XCTAssertTrue(wait { (try? String(contentsOf: file, encoding: .utf8)) ?? old != old })
        settle(0.6)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertNoThrow(try XMLDocument(contentsOf: file))
        XCTAssertTrue(text.contains("<path"))
        XCTAssertEqual(try String(contentsOf: Files.own.appendingPathComponent("Before Excalidraw/Doodle.svg"), encoding: .utf8), old)
        let other = folder.appendingPathComponent("logo.svg")
        try "<svg/>".write(to: other, atomically: true, encoding: .utf8)
        XCTAssertNil(NoteFile.read(other))  // someone else's picture is never opened, and never overwritten
        XCTAssertThrowsError(try NoteFile.write(text, to: other))
        open(try XCTUnwrap(NoteFile.read(file)), "y.svg")
        XCTAssertEqual(kinds, ["freedraw", "freedraw", "rectangle", "text"])
        XCTAssertEqual(one("e.text") as? String, "</metadata> & <b> 한글")
    }

    func testAFullNoteSavesFast() throws {
        guard let path = ProcessInfo.processInfo.environment["DOODLE_NOTE"] else { throw XCTSkip("needs a note") }
        open(try XCTUnwrap(NoteFile.read(URL(fileURLWithPath: path))))
        print("NOTE", js("const t = performance.now(); const { x, y } = excalidraw.getSceneElements()[0]; return excalidraw.getSceneElements().length") as Any)
        try picture("note")
        let t = Date()
        line(0.4, 0.5, 0.5, 0.5)
        print("NOTE stroke seconds", Date().timeIntervalSince(t))
        var said = 0.0
        let old = app.page.onMessage, start = Date()
        app.page.onMessage = { if $0 == "save" { said = Date().timeIntervalSince(start); print("NOTE bytes", ($1["text"] as? String)?.utf8.count ?? 0) }; old($0, $1) }
        var done = false
        app.page.call("flush") { _ in done = true }
        wait(20) { done }
        print("NOTE save seconds", said)
        let go = Date()
        tidy()
        print("NOTE straightened in seconds", Date().timeIntervalSince(go))
        XCTAssertGreaterThan(js("return excalidraw.getSceneElements().filter(e => e.type === 'text').length") as? Int ?? 0, 0, "its words are typed")
        try picture("note-straightened")
    }

    private func finger(_ x: CGFloat, _ y: CGFloat, id: Int = 1) -> FingerTouch {
        FingerTouch(id: id, position: CGPoint(x: x, y: y), pad: pad)
    }

    func testOneFingerDrawsAcrossTheWholeFrame() {
        open()
        app.trackpad.start(holding: nil)
        for i in 0...20 { app.trackpad.touches([finger(CGFloat(i) / 20, 1 - CGFloat(i) / 20)], at: Double(i) / 60); RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        app.trackpad.touches([], at: 1)
        settle()
        app.trackpad.stop()
        let f = app.area(aspect: app.trackpad.aspect), p = one("[e.x, e.y, e.x + e.points.at(-1)[0], e.y + e.points.at(-1)[1]]") as? [Double] ?? [0, 0, 0, 0]
        XCTAssertEqual(p[0], f.minX, accuracy: 0.6)  // top left of the trackpad is top left of the frame
        XCTAssertEqual(p[1], f.minY, accuracy: 0.6)
        XCTAssertEqual(p[2], f.maxX, accuracy: 0.6)
        XCTAssertEqual(p[3], f.maxY, accuracy: 0.6)
        XCTAssertEqual(f.width / f.height, pad.width / pad.height, accuracy: 0.01)  // circles stay round
    }

    func testTwoFingersNeverDraw() {
        open()
        app.trackpad.start(holding: nil)
        app.trackpad.touches([finger(0.5, 0.5)], at: 0)
        app.trackpad.touches([finger(0.5, 0.5), finger(0.6, 0.5, id: 2)], at: 0.03)
        app.trackpad.touches([finger(0.6, 0.6, id: 2)], at: 0.3)
        app.trackpad.touches([], at: 0.4)
        settle()
        XCTAssertEqual(kinds, [])
        app.trackpad.touches([finger(0.5, 0.5)], at: 1)
        app.trackpad.touches([], at: 1.1)
        settle()
        XCTAssertEqual(kinds, ["freedraw"])
        app.trackpad.stop()
    }

    /// Through the calls AppKit makes for a finger, resting palm included.
    func testTouchEventsReachThePage() {
        open()
        let palm = FakeTouch(id: 9, at: CGPoint(x: 0.1, y: 0.05), resting: true)
        app.trackpad.start(holding: nil)
        XCTAssertFalse(app.catcher.isHidden)
        for i in 0...20 {
            app.catcher.touchesMoved(with: FakeTouchEvent.with([palm, FakeTouch(id: 1, at: CGPoint(x: 0.2 + 0.03 * Double(i), y: 0.5))]))
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        app.catcher.touchesEnded(with: FakeTouchEvent.with([palm]))
        settle()
        XCTAssertEqual(kinds, ["freedraw"])
        XCTAssertGreaterThanOrEqual(one("e.points.length") as? Int ?? 0, 20)
        app.trackpad.stop()
        XCTAssertTrue(app.catcher.isHidden)
    }

    func testThePhoneDrawsErasesAndSeesShapes() {
        open()
        var sent: [[String: Any]] = []
        let old = app.page.onMessage
        app.page.onMessage = { if $0 == "phone", let m = $1["m"] as? [String: Any] { sent.append(m) }; old($0, $1) }
        app.page.call("status", ["phone": true, "theme": "light", "choice": "system"])
        app.page.call("scene", "v1")
        settle()
        XCTAssertEqual(sent.first?["t"] as? String, "scene")
        app.page.call("heard", ["t": "begin", "ink": "blue", "w": 1.2, "p": [100, 100, 0.5]] as [String: Any])
        for i in 1...10 { app.page.call("heard", ["t": "move", "p": [100 + i * 5, 100, 0.5], "q": [103 + i * 5, 100, 0.5]] as [String: Any]) }
        app.page.call("heard", ["t": "end"])
        settle(0.3)
        XCTAssertEqual(one("[e.strokeColor, e.points.length, e.width]").map { "\($0)" }, one("['#1971c2', 11, 50]").map { "\($0)" })
        let mine = sent.last { $0["t"] as? String == "add" }
        XCTAssertEqual(mine?["mine"] as? Bool, true)
        let id = (mine?["stroke"] as? [String: Any])?["id"] as? Int ?? -1
        type("r"); line(0.6, 0.5, 0.7, 0.6)
        settle(0.5)
        XCTAssertTrue((sent.last { $0["t"] as? String == "under" }?["svg"] as? String ?? "").contains("<path"))
        app.page.call("heard", ["t": "begin", "ink": "eraser", "p": [100, 100, 0.5]] as [String: Any])
        app.page.call("heard", ["t": "erase", "ids": [id]] as [String: Any])
        app.page.call("heard", ["t": "end"])
        settle()
        XCTAssertEqual(kinds, ["rectangle"])
        app.page.call("heard", ["t": "undo"])
        settle()
        XCTAssertEqual(kinds.sorted(), ["freedraw", "rectangle"])  // one undo brings it back
    }

    /// The phone's own page, as a phone gets it: served by the app, joined over its socket and touched there.
    /// One finger draws an even line, the thumb's button aims a dot on the Mac, the eraser takes whole strokes, and two
    /// fingers move and zoom the part of the page the phone shows.
    func testThePhonesOwnPage() throws {
        open()
        let said = app.server.onMessage, changed = app.server.onChange
        app.server = PhoneServer(port: 48731, key: "test", local: true)
        app.server.onMessage = said
        app.server.onChange = changed
        app.server.start()
        let phone = WKWebView(frame: NSRect(x: 0, y: 0, width: 393, height: 700))
        phone.setValue(false, forKey: "windowOcclusionDetectionEnabled")
        let glass = NSWindow(contentRect: phone.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        glass.isReleasedWhenClosed = false
        glass.contentView = phone
        glass.alphaValue = 0
        glass.ignoresMouseEvents = true
        glass.orderFrontRegardless()
        defer { glass.orderOut(nil) }
        for _ in 0..<5 where !app.server.connected {  // the first try can come before the server listens
            phone.load(URLRequest(url: URL(string: "http://127.0.0.1:48731/test")!))
            wait(3) { self.app.server.connected }
        }
        XCTAssertTrue(app.server.connected)

        // Fingers on the phone's page. `page`, `hold`, `bar`, `view` and the rest are the page's own.
        let hands = """
            const nap = ms => new Promise(r => setTimeout(r, ms))
            const touch = (el, type, id, x, y) => el.dispatchEvent(new PointerEvent(type, { pointerId: id, clientX: x, clientY: y, pointerType: 'touch', bubbles: true, cancelable: true }))
            const drag = async (id, x0, y0, x1, y1, n = 12) => { for (let i = 1; i <= n; i++) { await nap(8); touch(page, 'pointermove', id, x0 + (x1 - x0) * i / n, y0 + (y1 - y0) * i / n) } }
            const stroke = async (x0, y0, x1, y1) => { touch(page, 'pointerdown', 1, x0, y0); await drag(1, x0, y0, x1, y1); touch(page, 'pointerup', 1, x1, y1) }
            const both = async (a, b, a1, b1, n = 10) => {
              touch(page, 'pointerdown', 1, ...a); touch(page, 'pointerdown', 2, ...b)
              for (let i = 1; i <= n; i++) { await nap(8); for (const [id, p, q] of [[1, a, a1], [2, b, b1]]) touch(page, 'pointermove', id, p[0] + (q[0] - p[0]) * i / n, p[1] + (q[1] - p[1]) * i / n) }
              touch(page, 'pointerup', 1, ...a1); touch(page, 'pointerup', 2, ...b1); await nap(60)
            };

            """
        @discardableResult func on(_ script: String) -> Any? { js(hands + script, in: phone) }
        func numbers(_ script: String) -> [Double] { (on(script) as? [NSNumber])?.map(\.doubleValue) ?? [] }
        /// The part of the page the phone shows: x, y, width, height, and screen points for each unit of the page.
        func view() -> [Double] { numbers("return [view.x, view.y, view.w, H / k(), k()]") }
        func lines() -> [[Double]] {
            (js("return excalidraw.getSceneElements().map(e => [e.x, e.y, e.x + e.points.at(-1)[0], e.y + e.points.at(-1)[1], e.points.length, e.strokeWidth * 2.8, e.strokeOptions?.variability === 'constant' ? 1 : 0])") as? [[NSNumber]] ?? []).map { $0.map(\.doubleValue) }
        }
        func known() -> Int { (on("return strokes.size + sent.length * 100") as? Int) ?? -1 }  // the phone's copy, none still on its way
        let layers = app.marks.layer?.sublayers?.compactMap { $0 as? CAShapeLayer } ?? []
        let corners = try XCTUnwrap(layers.first), dot = try XCTUnwrap(layers.last)
        func onMac(_ r: CGRect) -> CGRect { app.marks.convert(app.page.place.inView(r), from: app.page) }
        func same(_ a: CGRect, _ b: CGRect, _ what: String, line: UInt = #line) {
            for (x, y) in [(a.minX, b.minX), (a.minY, b.minY), (a.width, b.width), (a.height, b.height)] { XCTAssertEqual(x, y, accuracy: 0.6, what, line: line) }
        }
        XCTAssertTrue(wait(10) { on("return !bar.hidden && !!view && !hold.hidden") as? Bool == true }, "the phone shows the page and its tools")
        var v = view()
        XCTAssertEqual(v.count, 5)
        same(corners.path?.boundingBoxOfPath ?? .zero, onMac(CGRect(x: v[0], y: v[1], width: v[2], height: v[3])), "the Mac marks the part the phone shows")
        XCTAssertEqual(corners.opacity, 1)

        // One finger draws, where it is, in one width.
        on("await stroke(100, 300, 220, 300)")
        XCTAssertTrue(wait { lines().count == 1 && known() == 1 })
        var all = lines()
        XCTAssertEqual(all[0][0], v[0] + 100 / v[4], accuracy: 0.02)
        XCTAssertEqual(all[0][1], v[1] + 300 / v[4], accuracy: 0.02)
        XCTAssertEqual(all[0][2], v[0] + 220 / v[4], accuracy: 0.02)
        XCTAssertEqual(all[0][4], 13)  // every point the finger gave
        XCTAssertEqual(all[0][5], 1.2, accuracy: 0.01)
        XCTAssertEqual(all[0][6], 1, "one width, however fast the finger went")

        // The thumb holds the button: the finger moves a dot on the Mac and draws nothing.
        XCTAssertEqual(on("touch(hold, 'pointerdown', 9, 60, 560); touch(page, 'pointerdown', 1, 150, 450); await drag(1, 150, 450, 250, 500); return mode") as? String, "aim")
        var spot = CGPoint(x: v[0] + 250 / v[4], y: v[1] + 500 / v[4])
        XCTAssertTrue(wait { !dot.isHidden && abs((dot.path?.boundingBoxOfPath.midX ?? -99) - onMac(CGRect(origin: spot, size: .zero)).minX) < 0.6 })
        XCTAssertEqual(dot.path?.boundingBoxOfPath.midY ?? -99, onMac(CGRect(origin: spot, size: .zero)).minY, accuracy: 0.6)
        XCTAssertEqual(dot.opacity, 1)
        XCTAssertEqual(lines().count, 1)
        // Let go, and the next line starts at the dot.
        XCTAssertEqual(on("touch(hold, 'pointerup', 9, 60, 560); const was = mode; await drag(1, 250, 500, 330, 500); touch(page, 'pointerup', 1, 330, 500); return was") as? String, "armed")
        XCTAssertTrue(wait { lines().count == 2 && known() == 2 })
        all = lines()
        XCTAssertEqual(all[1][0], Double(spot.x), accuracy: 0.02)
        XCTAssertEqual(all[1][1], Double(spot.y), accuracy: 0.02)
        XCTAssertEqual(all[1][2], v[0] + 330 / v[4], accuracy: 0.02)
        XCTAssertEqual(all[1][4], 13)
        XCTAssertTrue(wait { dot.opacity < 0.5 }, "the dot dims and stays where the finger lifted")
        XCTAssertFalse(dot.isHidden)

        // The eraser takes the whole line it crosses, and only that one. One undo brings it back.
        on("bar.querySelector('[data-ink=eraser]').click(); await nap(60); touch(page, 'pointerdown', 1, 160, 270); await drag(1, 160, 270, 160, 330, 8); touch(page, 'pointerup', 1, 160, 330)")
        XCTAssertTrue(wait { lines().count == 1 && known() == 1 })
        XCTAssertEqual(js("return excalidraw.getAppState().activeTool.type") as? String, "eraser")
        XCTAssertEqual(lines()[0], all[1])
        on("bar.querySelector('[data-undo]').click()")
        XCTAssertTrue(wait { lines().count == 2 && known() == 2 })
        XCTAssertEqual(lines().map { $0[4] }, [13, 13])
        on("bar.querySelector('[data-ink=black]').click()")

        // Two fingers move the part of the page the phone shows, then zoom it. They draw nothing.
        let old = corners.path?.boundingBoxOfPath ?? .zero
        on("await both([120, 300], [220, 300], [180, 340], [280, 340])")
        var now = view()
        XCTAssertEqual(now[0], v[0] - 60 / v[4], accuracy: 0.01)
        XCTAssertEqual(now[1], v[1] - 40 / v[4], accuracy: 0.01)
        XCTAssertEqual(now[2], v[2], accuracy: 0.01)
        XCTAssertTrue(wait { abs((corners.path?.boundingBoxOfPath.minX ?? 0) - onMac(CGRect(x: now[0], y: now[1], width: now[2], height: now[3])).minX) < 0.6 })
        same(corners.path?.boundingBoxOfPath ?? .zero, onMac(CGRect(x: now[0], y: now[1], width: now[2], height: now[3])), "the marks on the Mac moved with it")
        XCTAssertEqual((corners.path?.boundingBoxOfPath.minX ?? 0) - old.minX, -60 / v[4] * app.page.place.zoom, accuracy: 0.6)
        on("await both([146.5, 350], [246.5, 350], [96.5, 350], [296.5, 350])")
        v = now
        now = view()
        XCTAssertEqual(now[2], v[2] / 2, accuracy: 0.01)  // twice as close
        XCTAssertEqual(now[0] + now[2] / 2, v[0] + v[2] / 2, accuracy: 0.01)
        XCTAssertTrue(wait { abs((corners.path?.boundingBoxOfPath.width ?? 0) - old.width / 2) < 0.6 })
        XCTAssertEqual(lines().count, 2)
        // A line drawn now lands where the phone looks.
        on("await stroke(100, 300, 220, 300)")
        XCTAssertTrue(wait { lines().count == 3 && known() == 3 })
        all = lines()
        XCTAssertEqual(all[2][0], now[0] + 100 / now[4], accuracy: 0.02)
        XCTAssertEqual(all[2][1], now[1] + 300 / now[4], accuracy: 0.02)
        XCTAssertEqual(all[2][2] - all[2][0], 120 / now[4], accuracy: 0.02)
        spot = CGPoint(x: all[2][2], y: all[2][3])
        XCTAssertEqual(dot.path?.boundingBoxOfPath.midX ?? -99, onMac(CGRect(origin: spot, size: .zero)).minX, accuracy: 0.6)

        // The panel says how long a touch takes to reach the Mac.
        XCTAssertTrue(wait(5) { self.app.state.lag != nil })
        let lag = app.state.lag ?? ""
        XCTAssertNotNil(lag.range(of: #"^(Wi-Fi|Cable), \d+ ms \(slowest tenth \d+ ms\)$"#, options: .regularExpression), lag)
        print("PHONE lag on this Mac alone:", lag)
    }

    private func type(_ key: String) {
        js("(document.activeElement ?? document.body).dispatchEvent(new KeyboardEvent('keydown', { key: '\(key)', code: '\(key.count == 1 ? "Key" + key.uppercased() : key)', bubbles: true, cancelable: true }))")
        settle(0.05)
    }

    func testTextAndDialogs() throws {
        size(900, 1099)
        open()
        type("t")
        pen(0.4, 0.5, 0xC0, 0); pen(0.4, 0.5); pen(0.4, 0.5, 0xC0, 0)
        settle(0.3)
        app.page.insertText("hello 한글")
        settle(0.3)
        js("document.activeElement?.blur()"); settle(0.2)
        XCTAssertEqual(kinds, ["text"])
        XCTAssertEqual(one("e?.text") as? String, "hello 한글")
        for (name, dialog) in [("export", "{ name: 'imageExport' }"), ("mermaid", "{ name: 'ttd', tab: 'mermaid' }"), ("help", "{ name: 'help' }"), ("commands", "{ name: 'commandPalette' }")] {
            js("excalidraw.updateScene({ appState: { openDialog: \(dialog) } })")
            settle(1)
            XCTAssertNotNil(js("return document.querySelector('.Modal') ? 1 : null"), name)
            try picture(name)
            js("excalidraw.updateScene({ appState: { openDialog: null } })"); settle(0.2)
        }
        js("excalidraw.toggleSidebar({ name: 'default', tab: 'library' })"); settle(0.6)
        try picture("library")
        print("LIBRARY", js("return [...document.querySelectorAll('a')].map(a => a.href).find(h => h.includes('libraries')) ?? 'no link'") as Any)
    }

    /// "Add to Excalidraw" on libraries.excalidraw.com comes back as a doodle:// link.
    func testALibraryFromTheSiteIsAdded() throws {
        guard ProcessInfo.processInfo.environment["DOODLE_ONLINE"] != nil else { throw XCTSkip("needs the internet") }
        open()
        var saved = 0, asked = ""
        let old = app.page.onMessage
        app.page.onMessage = { if $0 == "library" { saved = ($1["text"] as? String)?.count ?? 0 }; old($0, $1) }
        js("window.confirm = t => { window.asked = t; return true }")
        js("excalidraw.toggleSidebar({ name: 'default', tab: 'library' })"); settle(0.5)
        let link = js("return [...document.querySelectorAll('a')].map(a => a.href).find(h => h.includes('libraries.excalidraw.com'))") as? String ?? ""
        let token = URLComponents(string: link)?.queryItems?.first { $0.name == "token" }?.value ?? ""
        let from = "https://libraries.excalidraw.com/libraries/youritjang/software-architecture.excalidrawlib".addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        app.application(NSApp, open: [URL(string: "doodle://library#addLibrary=\(from)&token=\(token)")!])
        wait(15) { saved > 1000 }
        asked = js("return window.asked ?? ''") as? String ?? ""
        settle(0.5)
        try picture("library-added")
        print("LIBRARY saved characters", saved, "asked:", asked, "error:", one("s.errorMessage") as Any)
        XCTAssertGreaterThan(saved, 1000)
    }

    func testHowFastThePenIs() {
        open()
        js("window.at = []; addEventListener('pointermove', () => at.push(Date.now()), true); window.frames = 0; const f = () => { frames++; requestAnimationFrame(f) }; f()")
        settle(0.5)
        var sent: [Double] = []
        pen(0.3, 0.5, 0xC0, 0); js("at.length = 0"); js("window.f0 = [frames, performance.now()]")
        for i in 0..<100 { sent.append(Date().timeIntervalSince1970 * 1000); pen(0.3 + Double(i) * 0.002, 0.5) }
        let rate = js("return (frames - f0[0]) / (performance.now() - f0[1]) * 1000") as? Double ?? 0
        pen(0.5, 0.5, 0xC0, 0); settle()
        let at = (js("return at") as? [Double] ?? []).suffix(99), lag = zip(at, sent.suffix(99)).map { $0 - $1 }.sorted()
        print("LAG events", at.count, "median ms", lag[lag.count / 2], "slowest tenth", lag[lag.count * 9 / 10], "frames a second", rate, js("return document.visibilityState") as Any)
    }

    /// The mouse's own button held while the pen lifts and lands again: the page still gets two strokes.
    func testAHeldMouseButtonDoesNotJoinStrokes() {
        open()
        mouseButtons = 1
        line(0.2, 0.5, 0.3, 0.5)
        line(0.6, 0.6, 0.7, 0.6)
        mouseButtons = 0
        line(0.6, 0.8, 0.7, 0.8)
        XCTAssertEqual(kinds, ["freedraw", "freedraw", "freedraw"])
        XCTAssertLessThan(js("return Math.max(...excalidraw.getSceneElements().map(e => e.width))") as? Double ?? 9999, app.penReach.width * 0.12)
    }

    /// A key as the Mac's keyboard sends it, through the window.
    private func key(_ k: String, _ code: UInt16) {
        for kind in [NSEvent.EventType.keyDown, .keyUp] {
            app.window.sendEvent(NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: app.window.windowNumber, context: nil, characters: k, charactersIgnoringModifiers: k, isARepeat: false, keyCode: code)!)
        }
        settle(0.1)
    }

    /// Keys go to the key window, so a stroke must make Doodle's the one, as a click does. A hidden app's window never is, so this counts the asking.
    func testAStrokeBringsTheKeys() {
        open()
        object_setClass(app.window, AskedWindow.self)
        AskedWindow.asked = 0
        line(0.2, 0.3, 0.3, 0.3)
        XCTAssertEqual(AskedWindow.asked, 1)
        key("e", 14)
        XCTAssertEqual(one("s.activeTool.type") as? String, "eraser")
        key("b", 11)
        XCTAssertEqual(one("s.activeTool.type") as? String, "freedraw")
    }

    /// The pen press that brings Doodle to the front lifts before Doodle takes the tablet. Taken halfway, the page would wait for the lift and take no keys.
    func testThePressThatOpensDoodleEnds() {
        open()
        var taken = 0
        app.startPen = { taken += 1 }
        app.retakePen = { [app] in app!.takePen() }
        mouseButtons = 1
        app.takePen()
        settle(0.2)
        XCTAssertEqual(taken, 0)
        mouseButtons = 0
        settle(0.2)
        XCTAssertEqual(taken, 1)
    }

    /// A drawing opens at its end: the last line of it, here words over a dash, is in the middle both ways, whatever is above.
    func testADrawingOpensAtItsEnd() throws {
        func stroke(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> String { "{\"ink\":\"black\",\"width\":1.2,\"hasPressure\":false,\"points\":[\(x),\(y),0.5,\(x + w),\(y + h),0.5]}" }
        let above = (0..<40).map { stroke(Double($0 % 2) * 1500 - 300, Double($0) * 100, 60, 20) }
        for (w, h) in [(1120.0, 760.0), (900, 1099), (1500, 600)] {
            size(w, h)  // and at once, as at launch
            for (name, end, middle) in [("line", [stroke(100, 6000, 40, 20), stroke(300, 6002, 40, 18), stroke(100, 6024, 10, 0)], [220.0, 6012]),
                                        ("shape", [stroke(700, 6000, 200, 300)], [800, 6150]), ("tall", [stroke(0, 6000, 200, 4000)], [100, 0])] {
                open("[" + (above + end).joined(separator: ",") + "]", name + "\(w).svg")
                let at = one("[s.width / 2 - s.scrollX, s.height / 2 - s.scrollY, s.zoom.value, s.height]") as? [Double] ?? [0, 0, 0, 0]
                XCTAssertEqual(at[0], middle[0], accuracy: 1, name)
                XCTAssertEqual(at[1], name == "tall" ? 10_000 - at[3] / 2 : middle[1], accuracy: 1, name)
                XCTAssertEqual(at[2], 1)
            }
        }
    }

    /// Control turns a press into a right click, so the keys held on the Mac's keyboard while the tests run stay out of them.
    func testHeldKeysReachThePage() {
        open()
        js("addEventListener('contextmenu', () => { window.asked = 1 }, true)")
        app.page.modifiers = { .control }
        line(0.4, 0.5, 0.4, 0.5, steps: 2)
        XCTAssertNotNil(js("return window.asked"))
    }

    /// U, or the button, until the Mac has read the page.
    private func tidy(_ press: String? = nil) {
        if let press { js(press) } else { type("u") }
        settle()
        XCTAssertTrue(wait(30) { js("return doodle.busy") as? Bool == false })
        settle()
    }

    /// U gives text of any font and size one look, clear of the arrow beside it, and takes a slip of the pen off it. One undo brings it back.
    func testTextGetsOneLook() throws {
        size(1120, 760)
        let text = { (words: String, x: Double, y: Double, size: Double, font: Int) -> [String: Any] in
            ["type": "text", "id": words, "text": words, "originalText": words, "x": x, "y": y, "width": size * 0.5 * Double(words.count), "height": size * 1.25, "fontSize": size, "fontFamily": font, "lineHeight": 1.25, "strokeColor": "#1e1e1e"]
        }
        let elements = [text("Slop", 380, 300, 44, 5), text("non-slop", 700, 310, 20, 6), text("b2b ai saas", 400, 400, 11, 8), text("makes u go", 505, 200, 11, 6), text("i.e. goose", 520, 216, 11, 6),
                        ["type": "arrow", "id": "a", "x": 500, "y": 500, "width": 0, "height": 400, "points": [[0, 0], [0, -400]]],
                        ["type": "freedraw", "id": "slip", "x": 522, "y": 206, "width": 1, "height": 3, "points": [[0, 0], [1, 1], [1, 3]]]] as [[String: Any]]
        open(String(decoding: try JSONSerialization.data(withJSONObject: ["elements": elements]), as: UTF8.self))
        XCTAssertEqual(js("return document.fonts.check('20px Nunito', 'non-slop')") as? Bool, true, "its font is there when it is drawn")
        let look = "return excalidraw.getSceneElements().map(e => [e.type, e.x, e.y, e.width, e.fontSize, e.fontFamily].join()).join(' ')"
        let before = js(look) as? String
        try picture("look-before")
        tidy()
        try picture("look-after")
        let texts = js("return excalidraw.getSceneElements().filter(e => e.type === 'text').map(e => [e.fontSize, e.fontFamily, e.x, e.x + e.width])") as? [[Double]] ?? []
        XCTAssertEqual(texts.count, 5)
        XCTAssertEqual(Set(texts.map { $0[0] }).count, 1, "one size")
        XCTAssertEqual(Set(texts.map { $0[1] }), [6], "one font")
        XCTAssertTrue(texts.allSatisfy { $0[3] < 500 || $0[2] > 500 }, "none crosses the arrow")
        XCTAssertEqual(js("return excalidraw.getSceneElements().filter(e => e.type === 'freedraw').length") as? Int, 0, "the slip is gone")
        js("doodle.undo()"); settle()
        XCTAssertEqual(js(look) as? String, before, "one undo")
    }

    /// Slanted, climbing words become text in the same colour and place, and one undo brings the ink back.
    func testHandwritingIsTyped() throws {
        size(1120, 760)
        open()
        let letters = try String(contentsOf: Self.repo.appendingPathComponent("web/letters/EMSDelight.svg"), encoding: .utf8)
        app.page.callAsyncJavaScript("window.pens = new DOMParser().parseFromString(text, 'text/xml')", arguments: ["text": letters], in: nil, in: .page)
        js("""
            const shapes = [], say = (words, x0, y0, ink) => { let x = 0
              for (const c of words) { const g = [...pens.querySelectorAll('glyph')].find(g => g.getAttribute('unicode') === c)
                for (const d of (g.getAttribute('d') ?? '').split(/(?=M)/)) { if (!d.trim()) continue
                  const p = document.createElementNS('http://www.w3.org/2000/svg', 'path'); p.setAttribute('d', d); const n = Math.max(4, Math.round(p.getTotalLength() / 25))
                  shapes.push({ ink, width: 1.2, hasPressure: false, points: Array.from({ length: n + 1 }, (_, i) => p.getPointAtLength(p.getTotalLength() * i / n)).flatMap(q => {
                    const a = (x + q.x + q.y * .25) * .06, b = -q.y * .06 + 1.2 * Math.sin(a / 9); return [x0 + a, y0 + b - a * .15, .5] }) }) }
                x += +g.getAttribute('horiz-adv-x') * 1.1 } }
            say('everything original', 200, 300, 'black'); say('makes people happy', 200, 420, 'red'); say('xqzvk', 200, 560, 'black')
            for (let i = 0; i < 10; i++) { const a = i * .698, r = i ? 46 : 34  // a sun: a circle and nine rays
              shapes.push({ ink: 'green', width: 1.2, hasPressure: false, points: Array.from({ length: i ? 6 : 50 }, (_, k) => i ? [960 + (r + 4 * k) * Math.cos(a), 330 + (r + 4 * k) * Math.sin(a), .5] : [960 + r * Math.cos(k * .13), 330 + r * Math.sin(k * .13), .5]).flat() }) }
            await doodle.open('x.svg', JSON.stringify(shapes))
            """)
        settle()
        let look = "return excalidraw.getSceneElements().map(e => [e.x, e.y, e.width, e.height].map(v => Math.round(v * 100) / 100).join()).join(' ')"
        let sun = "return excalidraw.getSceneElements().filter(e => e.strokeColor === '#22ad57').flatMap(e => [e.x, e.y, e.width, e.height].map(Math.round))", sunBefore = js(sun) as? [Double]
        XCTAssertEqual(sunBefore?.count, 40)
        let before = js(look) as? String
        try picture("type-before")
        let start = Date()
        tidy()
        let texts = js("return excalidraw.getSceneElements().filter(e => e.type === 'text').map(e => [e.text, e.strokeColor, e.x, e.y + e.height / 2])") as? [[Any]] ?? []
        print("TYPED", texts, "seconds", Date().timeIntervalSince(start))
        try picture("type-after")
        let words = texts.map { ($0[0] as? String ?? "").lowercased() }
        XCTAssertEqual(words.filter { $0 == "everything original" || $0 == "makes people happy" }.count, 2, "each line is one text")
        let red = texts.first { ($0[0] as? String)?.lowercased().contains("happy") == true }
        XCTAssertEqual(red?[1] as? String, "#f0443a", "in its own colour")
        XCTAssertEqual(red?[2] as? Double ?? 0, 205, accuracy: 25, "where it was")
        XCTAssertEqual(red?[3] as? Double ?? 0, 385, accuracy: 45)
        XCTAssertEqual(js(sun) as? [Double], sunBefore, "a drawing keeps its shape and place")
        js("doodle.undo()"); settle()
        XCTAssertEqual(js(look) as? String, before, "one undo brings the ink back")
        // Undo while it is still reading does too, and nothing comes after it.
        type("u"); js("doodle.undo()"); settle(3)
        XCTAssertEqual(js(look) as? String, before)
    }

    /// Characters made of separate strokes, on a line that climbs: each one keeps its parts where they were.
    func testCharactersStayWhole() {
        open()
        js("""
            const strokes = [], bar = (x0, y0, x1, y1) => strokes.push([...Array(9)].map((_, i) => [x0 + (x1 - x0) * i / 8, y0 + (y1 - y0) * i / 8]))
            for (let i = 0; i < 6; i++) {
              const x = 200 + i * 70, y = 500 - i * 12
              bar(x + 8, y, x + 36, y); bar(x, y + 16, x + 44, y + 15); bar(x + 22, y + 15, x + 2, y + 44); bar(x + 24, y + 22, x + 44, y + 44)
            }
            window.parts = () => { const e = excalidraw.getSceneElements(); return e.map((p, i) => [p.x - e[i - i % 4].x, p.y - e[i - i % 4].y]).flat() }
            window.feet = () => excalidraw.getSceneElements().filter((_, i) => i % 4 === 2).map(e => e.y + e.height)
            window.strokes = strokes
            """)
        line(0.5, 0.9, 0.52, 0.9)
        js("""
            const one = excalidraw.getSceneElements()[0]
            excalidraw.updateScene({ elements: strokes.map((p, i) => ({ ...one, id: 'c' + i, index: null, x: p[0][0], y: p[0][1], pressures: [], points: p.map(q => [q[0] - p[0][0], q[1] - p[0][1]]),
              width: Math.abs(p[8][0] - p[0][0]), height: Math.abs(p[8][1] - p[0][1]) })) })
            """)
        settle(0.2)
        let before = js("return parts()") as? [Double] ?? [], rose = js("return feet()") as? [Double] ?? []
        tidy(); settle(0.2)
        let after = js("return parts()") as? [Double] ?? [], level = js("return feet()") as? [Double] ?? []
        XCTAssertEqual(before.count, 48); XCTAssertEqual(after.count, 48)
        let most = zip(before, after).map { abs($0 - $1) }.max() ?? 99
        print("WHOLE parts moved at most", most, "feet from", (rose.max() ?? 0) - (rose.min() ?? 0), "to", (level.max() ?? 99) - (level.min() ?? 0))
        XCTAssertLessThan(most, 12)
        XCTAssertLessThan((level.max() ?? 99) - (level.min() ?? 0), 15)
    }

    /// Two lines written uphill and leaning come out level and upright, in their places; one undo brings them back. They are no words.
    func testHandwritingIsStraightened() throws {
        let said = app.page.onMessage
        app.page.onMessage = { [app] name, m in name == "read" ? app!.page.call("answer", m["id"] ?? "", "[]") : said(name, m) }
        size(900, 1099)
        open()
        // Words of l, o and n, 24 high, turned 14 degrees up and leaning 12 back; and an arrow on its own.
        js("""
            const { sin, cos, tan, PI } = Math, turn = -14 * PI / 180, k = tan(12 * PI / 180), strokes = []
            const put = (x0, y0, pts) => strokes.push(pts.map(([x, y]) => { const a = x + y * k; return [x0 + a * cos(turn) - y * sin(turn), y0 + a * sin(turn) + y * cos(turn)] }))
            const row = n => Array.from({ length: n + 1 }, (_, i) => i / n)
            const glyph = { l: x => row(12).map(t => [x, -24 + 24 * t]), o: x => row(20).map(t => [x + 6 - 6 * sin(2 * PI * t), -6 - 6 * cos(2 * PI * t)]), n: x => row(20).map(t => [x + 10 * t, t < .2 ? -60 * t : t > .8 ? -60 * (1 - t) : -12]) }
            ;['lonol nollo', 'noll lono'].forEach((words, i) => [...words].forEach((c, n) => glyph[c] && put(120, 500 + i * 70, glyph[c](n * 17))))
            window.uphill = strokes.length
            strokes.push(row(20).map(t => [600, 700 - 120 * t]), row(20).map(t => [130 + 150 * t, 535]))
            const shape = pts => ({ ink: 'black', width: 1.2, hasPressure: false, points: pts.flatMap(p => [...p, .5]) })
            await doodle.open('x.svg', JSON.stringify(strokes.map(shape)))
            """)
        settle()
        let measure = """
            const all = excalidraw.getSceneElements().slice(0, uphill).map(e => e.points.map(p => [p[0] + e.x, p[1] + e.y]))
            const foot = s => Math.max(...s.map(p => p[1])), spread = a => Math.max(...a) - Math.min(...a)
            const lean = s => Math.abs((s.at(-1)[0] - s[0][0]) / (s.at(-1)[1] - s[0][1]))
            const l = all.filter((_, i) => 'lonolnollonolllono'[i] === 'l')
            const [arrow, under] = excalidraw.getSceneElements().slice(uphill)
            return [spread(all.slice(0, 10).map(foot)), spread(all.slice(10).map(foot)), Math.max(...l.map(lean)), arrow.x, arrow.y + under.x + under.y + under.height, all[0][0][0], all[10][0][1] - all[0][0][1]]
            """
        let before = try XCTUnwrap(js(measure) as? [Double])
        XCTAssertGreaterThan(before[0], 35)
        try picture("tidy-before")
        tidy()
        let after = try XCTUnwrap(js(measure) as? [Double])
        print("TIDY before", before, "after", after)
        try picture("tidy-after")
        XCTAssertLessThan(after[0], 2, "the first line stands on one height")
        XCTAssertLessThan(after[1], 2)
        XCTAssertLessThan(after[2], 0.05, "an l is upright")
        XCTAssertEqual(after[3], before[3]); XCTAssertEqual(after[4], before[4])  // the arrow and the underline stay
        XCTAssertGreaterThan(after[6], 30, "the second line is still under the first")
        js("doodle.undo()"); settle()
        XCTAssertEqual(try XCTUnwrap(js(measure) as? [Double])[0], before[0], accuracy: 0.001)
        // Only what is selected, when something is.
        js("const e = excalidraw.getSceneElements(); excalidraw.updateScene({ appState: { selectedElementIds: Object.fromEntries(e.slice(0, 10).map(e => [e.id, true])) } })")
        tidy("document.querySelector('[data-testid=toolbar-straighten]').click()")
        let part = try XCTUnwrap(js(measure) as? [Double])
        XCTAssertLessThan(part[0], 2)
        XCTAssertEqual(part[1], before[1], accuracy: 0.001)
    }

    /// Turns of a mouse wheel with Control held, as macOS sends them.
    private func turnWheel(_ lines: Int32, control: Bool = true, pixels: Bool = false, slow: Bool = false, coasting: Bool = false) {
        let e = CGEvent(scrollWheelEvent2Source: nil, units: pixels ? .pixel : .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)!
        e.flags = control ? .maskControl : []
        if slow { e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0.1) }
        if coasting { e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2) }
        let at = app.window.convertPoint(toScreen: NSPoint(x: 560, y: 380))
        e.location = CGPoint(x: at.x, y: NSScreen.screens[0].frame.maxY - at.y)
        app.page.scrollWheel(with: NSEvent(cgEvent: e)!)
    }

    /// On a page full of strokes, seen from afar so that all of them show, each step of a pinch reaches the page within a few frames.
    func testPinchKeepsUp() throws {
        size(1600, 1000)
        open()
        js("""
            const curl = (x, y, n) => Array.from({ length: 60 }, (_, i) => [x + i * 2 + 12 * Math.sin(i / 3 + n), y + 30 * Math.cos(i / 4 + n), .5]).flat()
            await doodle.open('x.svg', JSON.stringify(Array.from({ length: 500 }, (_, n) => ({ ink: 'black', width: 1.2, hasPressure: false, points: curl(n % 25 * 150, Math.floor(n / 25) * 90, n) }))))
            excalidraw.updateScene({ appState: { zoom: { value: .3 }, scrollX: 200, scrollY: 300 } })
            window.steps = []; let last = 0
            const f = () => { const z = excalidraw.getAppState().zoom.value; if (z !== last) { last = z; steps.push(Date.now()) } requestAnimationFrame(f) }; f()
            """)
        settle(0.6)
        js("steps.length = 0")
        var sent: [Double] = []
        pinch(0, 1)
        for i in 0..<60 { sent.append(Date().timeIntervalSince1970 * 1000); pinch(i % 20 < 10 ? 0.02 : -0.02, 2); RunLoop.main.run(until: Date().addingTimeInterval(0.016)) }
        pinch(0, 4)
        settle(0.3)
        let steps = js("return steps") as? [Double] ?? [], late = sent.compactMap { s in steps.first { $0 >= s }.map { $0 - s } }.sorted()
        print("PINCH seen", steps.count, "of 60, late median", late[late.count / 2], "90th", late[late.count * 9 / 10], "worst", late.last!)
        XCTAssertGreaterThan(steps.count, 45)
        XCTAssertLessThan(late[late.count / 2], 34)
    }

    /// Slow clicks of a mouse wheel each count and run into each other; a swipe of two fingers is no leap, and stops when they lift.
    func testEachWayToZoomFeelsRight() {
        open()
        let zoom = { self.js("return excalidraw.getAppState().zoom.value") as? Double ?? 0 }
        js("window.seen = []; const f = () => { seen.push(excalidraw.getAppState().zoom.value); requestAnimationFrame(f) }; f()")
        for _ in 0..<8 { turnWheel(1, slow: true); RunLoop.main.run(until: Date().addingTimeInterval(0.11)) }
        let still = js("const s = seen.slice(20, 90); return s.filter((z, i) => i && z === s[i - 1]).length") as? Int ?? 99
        settle(0.7)
        let wheel = zoom()
        print("WHEEL eight slow clicks", wheel, "frames standing still", still)
        XCTAssertEqual(wheel, exp(8 * 0.094), accuracy: 0.15)
        XCTAssertLessThan(still, 25)
        for _ in 0..<30 { turnWheel(-8, pixels: true); RunLoop.main.run(until: Date().addingTimeInterval(0.008)) }
        settle(0.4)
        let fingers = zoom()
        XCTAssertEqual(fingers, wheel * exp(-30 * 8 * 0.004), accuracy: 0.1)
        for _ in 0..<10 { turnWheel(-8, pixels: true, coasting: true) }
        settle(0.3)
        XCTAssertEqual(zoom(), fingers, accuracy: 0.001, "coasting does not go on zooming")
    }

    /// A pinch on the trackpad, as macOS sends it: phase 1 begins, 2 goes on, 4 ends.
    private func pinch(_ by: Double, _ phase: Int64) {
        let e = CGEvent(source: nil)!
        e.type = CGEventType(rawValue: 29)!
        for (field, value) in [(110, 8), (132, phase)] as [(UInt32, Int64)] { e.setIntegerValueField(CGEventField(rawValue: field)!, value: value) }
        e.setDoubleValueField(CGEventField(rawValue: 113)!, value: by)
        let at = app.window.convertPoint(toScreen: NSPoint(x: 700, y: 480))
        e.location = CGPoint(x: at.x, y: NSScreen.screens[0].frame.maxY - at.y)
        guard let event = NSEvent(cgEvent: e), event.type == .magnify else { return XCTFail("no pinch") }
        app.page.magnify(with: event)
    }

    func testControlWheelZoomsSmoothly() throws {
        var drawing = "[]"
        if let path = ProcessInfo.processInfo.environment["DOODLE_NOTE"] { drawing = NoteFile.read(URL(fileURLWithPath: path)) ?? drawing }
        open(drawing)
        pen(0.5, 0.5, 0xC0, 0)
        js("""
            window.seen = []
            const tick = t => { seen.push([t, excalidraw.getAppState().zoom.value]); requestAnimationFrame(tick) }; requestAnimationFrame(tick)
            """)
        settle(0.3)
        for i in 0..<12 { turnWheel(i < 6 ? 2 : -2); RunLoop.main.run(until: Date().addingTimeInterval(0.06)) }
        settle(0.8)
        let seen = js("return seen") as? [[Double]] ?? []
        let gaps = zip(seen, seen.dropFirst()).map { $1[0] - $0[0] }.sorted(), jumps = zip(seen, seen.dropFirst()).map { abs(log($1[1] / $0[1])) }
        print("ZOOM frames", seen.count, "gap median", gaps[gaps.count / 2], "95th", gaps[gaps.count * 95 / 100], "worst", gaps.last!, "largest step %", (exp(jumps.max()!) - 1) * 100, "changes", jumps.filter { $0 > 0 }.count, "top", seen.map { $0[1] }.max()!, "end", seen.last![1])
        XCTAssertLessThan(exp(jumps.max()!) - 1, 0.08)  // no frame leaps
        XCTAssertGreaterThan(jumps.filter { $0 > 0 }.count, 40)
        XCTAssertGreaterThan(seen.map { $0[1] }.max()!, 1.5)
        // The spot under the pointer stays under it.
        let y = app.page.convert(NSPoint(x: 560, y: 380), from: nil).y
        let spot = "const s = excalidraw.getAppState(); return [560 / s.zoom.value - s.scrollX, \(y) / s.zoom.value - s.scrollY]"
        let held = js(spot) as? [Double] ?? []
        turnWheel(3); settle(0.6)
        let after = js(spot) as? [Double] ?? []
        for (a, b) in zip(held, after) { XCTAssertEqual(a, b, accuracy: 1) }
    }

    func testLooks() throws {
        app.window.appearance = NSAppearance(named: .darkAqua)
        for (w, h) in [(600.0, 1131.0), (1120, 760)] {
            size(w, h)
            settle(0.5)
            open()
            line(0.3, 0.5, 0.6, 0.7)
            print("LOOK \(Int(w)):", kinds, app.page.place, one("[s.activeTool.type, s.currentItemStrokeWidthKey, e?.strokeWidth, e?.points.length, s.width, s.height, isSecureContext, !!navigator.clipboard]") as Any)
            try picture("look-\(Int(w))")
        }
    }
}

private final class FakeTouch: NSTouch {
    private let fakeID: NSNumber, at: CGPoint, rests: Bool
    init(id: Int, at: CGPoint, resting: Bool = false) {
        fakeID = NSNumber(value: id)
        self.at = at
        rests = resting
        super.init()
    }
    override var identity: any NSCopying & NSObjectProtocol { fakeID }
    override var normalizedPosition: NSPoint { at }
    override var isResting: Bool { rests }
    override var deviceSize: NSSize { NSSize(width: 453, height: 283) }
    override var phase: NSTouch.Phase { .touching }
}

private final class FakeTouchEvent: NSEvent {
    private var fakes: Set<NSTouch> = []
    static func with(_ touches: [FakeTouch]) -> FakeTouchEvent {
        let e = FakeTouchEvent()
        e.fakes = Set(touches)
        return e
    }
    override func touches(matching phase: NSTouch.Phase, in view: NSView?) -> Set<NSTouch> { fakes }
}
