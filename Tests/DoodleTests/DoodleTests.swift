import AppKit
import XCTest
@testable import Doodle

final class DoodleTests: XCTestCase {
    private var app: Doodle!
    private let pad = CGSize(width: 453, height: 283)

    override func setUp() {
        Freehand.resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Resources").standardizedFileURL
        _ = NSApplication.shared
        app = Doodle()
        app.saves = false
        app.build()  // the window is never shown
        app.root.layoutSubtreeIfNeeded()
        app.center()
    }

    private func finger(_ x: CGFloat, _ y: CGFloat, id: Int = 1) -> FingerTouch {
        FingerTouch(id: id, position: CGPoint(x: x, y: y), pad: pad)
    }

    func testOneFingerDrawsAcrossTheWholeFrame() {
        app.trackpad.start(holdPointer: false)
        app.trackpad.touches([finger(0, 1)], at: 0)
        app.trackpad.touches([finger(1, 0)], at: 0.1)
        app.trackpad.touches([], at: 0.2)
        let p = app.canvas.strokes[0].points, f = app.frame(aspect: app.trackpad.aspect)
        XCTAssertEqual(p[0], f.minX, accuracy: 0.01)  // top left of the trackpad is top left of the frame
        XCTAssertEqual(p[1], f.minY, accuracy: 0.01)
        XCTAssertEqual(p[3], f.maxX, accuracy: 0.01)
        XCTAssertEqual(p[4], f.maxY, accuracy: 0.01)
        XCTAssertEqual(f.width / f.height, pad.width / pad.height, accuracy: 0.01)  // circles stay round
    }

    func testTwoFingersNeverDraw() {
        app.trackpad.start(holdPointer: false)
        app.trackpad.touches([finger(0.5, 0.5)], at: 0)
        app.trackpad.touches([finger(0.5, 0.5), finger(0.6, 0.5, id: 2)], at: 0.05)
        app.trackpad.touches([finger(0.6, 0.6, id: 2)], at: 0.3)
        app.trackpad.touches([], at: 0.4)
        XCTAssertTrue(app.canvas.strokes.isEmpty)
        app.trackpad.touches([finger(0.5, 0.5)], at: 1)
        app.trackpad.touches([], at: 1.1)
        XCTAssertEqual(app.canvas.strokes.count, 1)
    }

    func testUndoRedoClear() {
        let c = app.canvas
        for i in 0..<3 { c.begin(.pointer, at: CGPoint(x: 100 * i, y: 0)); c.end(.pointer) }
        c.undo(); XCTAssertEqual(c.strokes.count, 2)
        c.redo(); XCTAssertEqual(c.strokes.count, 3)
        c.clear(); XCTAssertEqual(c.strokes.count, 0)
        c.undo(); XCTAssertEqual(c.strokes.count, 3)
    }

    func testEraserTakesWholeStrokesInOneUndo() {
        let c = app.canvas
        for y in [100.0, 200, 300] {
            c.begin(.pointer, at: CGPoint(x: 0, y: y))
            c.extend(.pointer, to: CGPoint(x: 400, y: y))
            c.end(.pointer)
        }
        let before = c.strokes.map(\.id)
        c.begin(.pointer, at: CGPoint(x: 200, y: 60), ink: .eraser)
        c.extend(.pointer, to: CGPoint(x: 200, y: 240))  // one fast move across the first two
        c.end(.pointer)
        XCTAssertEqual(c.strokes.map(\.id), [before[2]])
        c.undo()
        XCTAssertEqual(c.strokes.map(\.id), before)  // back, and in the same order
        c.begin(.pointer, at: CGPoint(x: 600, y: 200), ink: .eraser)
        c.end(.pointer)
        XCTAssertEqual(c.strokes.count, 3)
    }

    func testNoteFileRoundTripAndRefusals() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("Doodle.svg")
        try NoteFile.write([Stroke(ink: .red, width: 7, hasPressure: false, points: [10, 10, 0.5, 90, 40, 0.5])], to: file)
        let back = try XCTUnwrap(NoteFile.read(file))
        XCTAssertEqual(back[0].points, [10, 10, 0.5, 90, 40, 0.5])
        XCTAssertNoThrow(try XMLDocument(contentsOf: file))
        let other = dir.appendingPathComponent("logo.svg")
        try "<svg/>".write(to: other, atomically: true, encoding: .utf8)
        XCTAssertNil(NoteFile.read(other))  // someone else's picture is never opened, so never overwritten
    }

    func testFingerInkIsOneWidthAtAnySpeed() {
        func height(_ step: Double) -> CGFloat {
            Stroke(ink: .black, width: 7, hasPressure: false, points: (0..<30).flatMap { [Double($0) * step, 0, 0.5] }).path.boundingBox.height
        }
        XCTAssertEqual(height(1), 7, accuracy: 0.3)
        XCTAssertEqual(height(40), 7, accuracy: 0.3)
    }

    func testLineWidthIsTheChosenOneAtAnyZoom() {
        app.scroll.magnification = 3
        app.setSize(12)
        app.canvas.begin(.pointer, at: .zero)
        app.canvas.end(.pointer)
        XCTAssertEqual(app.canvas.strokes[0].width, 12)
        XCTAssertEqual(Doodle().state.size, 2.5)
    }

    func testPressingHarderDoesNotWidenInk() {
        func height(_ pressure: (Int) -> Double) -> CGFloat {
            var s = Stroke(ink: .black, width: 10, hasPressure: false, points: [])
            for i in 0..<40 { s.points += [Double(i) * 5, 0, pressure(i)] }
            return s.path.boundingBox.height
        }
        XCTAssertEqual(height { _ in 0.1 }, 10, accuracy: 0.3)
        XCTAssertEqual(height { _ in 1 }, 10, accuracy: 0.3)
        XCTAssertEqual(height { Double($0) / 40 }, 10, accuracy: 0.3)
    }

    func testLongStrokeKeepsUp() {
        app.canvas.begin(.pointer, at: .zero)
        for i in 0..<2000 { app.canvas.extend(.pointer, to: CGPoint(x: Double(i), y: 100 * sin(Double(i) / 30))) }
        let start = Date()
        for i in 0..<20 { app.canvas.extend(.pointer, to: CGPoint(x: 2000 + i, y: 0)) }
        let ms = Date().timeIntervalSince(start) * 50
        print("2,000-point stroke: \(ms) ms per move")
        XCTAssertLessThan(ms, 16)
    }

    /// Through the NSResponder calls AppKit makes for a finger, resting palm included.
    func testTouchEventsReachThePage() {
        let palm = FakeTouch(id: 9, at: CGPoint(x: 0.1, y: 0.05), resting: true)
        app.canvas.touchesBegan(with: FakeTouchEvent.with([FakeTouch(id: 1, at: CGPoint(x: 0.2, y: 0.5))]))
        XCTAssertFalse(app.canvas.strokes.count > 0, "off until trackpad mode is on")
        app.trackpad.start(holdPointer: false)
        app.canvas.touchesBegan(with: FakeTouchEvent.with([palm, FakeTouch(id: 1, at: CGPoint(x: 0.2, y: 0.5))]))
        for i in 1...20 {
            app.canvas.touchesMoved(with: FakeTouchEvent.with([palm, FakeTouch(id: 1, at: CGPoint(x: 0.2 + 0.03 * Double(i), y: 0.5))]))
        }
        app.canvas.touchesEnded(with: FakeTouchEvent.with([palm]))
        XCTAssertEqual(app.canvas.strokes.count, 1)
        XCTAssertEqual(app.canvas.strokes[0].points.count / 3, 21)
        let f = app.frame(aspect: app.trackpad.aspect)
        XCTAssertEqual(app.canvas.strokes[0].points[60], f.minX + 0.8 * f.width, accuracy: 0.5)
    }

    /// System mouse events carrying tablet data, as a pen tablet's driver sends them.
    func testTabletEventsCarryPressure() throws {
        func pen(_ type: CGEventType, _ x: Double, _ pressure: Double) throws -> NSEvent {
            let e = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: x, y: 300), mouseButton: .left))
            e.setIntegerValueField(.mouseEventSubtype, value: Int64(CGEventMouseSubtype.tabletPoint.rawValue))
            e.setDoubleValueField(.mouseEventPressure, value: pressure)
            e.setDoubleValueField(.tabletEventPointPressure, value: pressure)
            return try XCTUnwrap(NSEvent(cgEvent: e))
        }
        app.canvas.mouseDown(with: try pen(.leftMouseDown, 300, 0.2))
        app.canvas.mouseDragged(with: try pen(.leftMouseDragged, 340, 0.8))
        app.canvas.mouseUp(with: try pen(.leftMouseUp, 340, 0))
        let s = app.canvas.strokes[0]
        XCTAssertFalse(s.hasPressure)  // kept with the points, not drawn
        XCTAssertEqual(s.points[2], 0.2, accuracy: 0.02)
        XCTAssertEqual(s.points[5], 0.8, accuracy: 0.02)
        XCTAssertEqual(s.points[3] - s.points[0], 40, accuracy: 0.5)
    }

    /// Reports as the Huion H640P sends them: 32,000 by 20,000 across 160 by 100 mm.
    private func pen(_ x: Double, _ y: Double, _ pressure: Int = 4000, switches: UInt8 = 0xC1) -> PenTablet.Report? {
        let (x, y) = (Int(x * 32_000), Int(y * 20_000))
        let words: [UInt8] = [x, y, pressure].flatMap { (v: Int) -> [UInt8] in [UInt8(v & 255), UInt8(v >> 8)] }
        let b: [UInt8] = [10, switches] + words + [0, 0]
        return b.withUnsafeBufferPointer { PenTablet.Report($0, max: CGSize(width: 32_000, height: 20_000)) }
    }

    func testAllOfTheTabletDrawsInAnyWindow() {
        // The second is a third of a screen, tall and narrow.
        for size in [NSSize(width: 1120, height: 760), NSSize(width: 600, height: 1131), NSSize(width: 1500, height: 600)] {
            app.window.setContentSize(size)
            app.root.layoutSubtreeIfNeeded()
            let b = app.root.bounds, a = app.penArea
            XCTAssertEqual(b.size, size)
            XCTAssertTrue(b.contains(a))
            XCTAssertTrue(abs(a.width - b.width) < 0.01 || abs(a.height - b.height) < 0.01)  // as big as fits
            let steps = (0...20).map { app.penPoint(CGPoint(x: Double($0) / 20, y: Double($0) / 20)) }
            for (p, q) in zip(steps, steps.dropFirst()) {  // no dead strip: every part of the tablet moves the pen, evenly
                XCTAssertEqual(q.x - p.x, a.width / 20, accuracy: 1.01)
                XCTAssertEqual(p.y - q.y, a.height / 20, accuracy: 1.01)
            }
            XCTAssertEqual(a.width / 160, a.height / 100, accuracy: 0.01)  // 10 mm is as long across as down
        }
    }

    func testPenReportsDrawWithPressure() throws {
        app.penSaid(pen(0.4, 0.5, 0, switches: 0xC0))  // hovering
        app.penSaid(pen(0.4, 0.5, 1000))
        app.penSaid(pen(0.6, 0.5, 8191))
        app.penSaid(pen(0.6, 0.5, 0, switches: 0xC0))
        app.penSaid(pen(0.9, 0.9, 0, switches: 0x80))  // out of range
        XCTAssertEqual(app.canvas.strokes.count, 1)
        let s = app.canvas.strokes[0], from = app.canvas.convert(app.penPoint(CGPoint(x: 0.4, y: 0.5)), from: app.root)
        XCTAssertEqual(s.points.count, 6)
        XCTAssertEqual(s.points[0], from.x, accuracy: 0.01)
        XCTAssertEqual(s.points[1], from.y, accuracy: 0.01)
        XCTAssertEqual(s.points[2], 1000.0 / 8191, accuracy: 0.001)
        XCTAssertEqual(s.points[5], 1, accuracy: 0.001)
    }

    func testPenButtonSwitchesToTheEraserAndBack() {
        func press(_ button: UInt8) {  // held for a while, as a finger does
            for _ in 0..<20 { app.penSaid(pen(0.2, 0.2, 0, switches: 0xC0 | button)) }
            app.penSaid(pen(0.2, 0.2, 0, switches: 0xC0))
        }
        func line(_ y: Double) {
            app.penSaid(pen(0.4, y))
            app.penSaid(pen(0.6, y))
            app.penSaid(pen(0.6, y, 0, switches: 0xC0))
        }
        for (button, ink) in [(UInt8(2), Ink.black), (4, .blue), (2, .red)] {  // the H640P's two buttons
            app.pick(ink)
            line(0.5)
            XCTAssertEqual(app.canvas.strokes.map(\.ink), [ink])
            press(button)
            XCTAssertEqual(app.state.ink, .eraser)
            line(0.5)
            XCTAssertTrue(app.canvas.strokes.isEmpty)
            press(button)
            XCTAssertEqual(app.state.ink, ink)
        }
        app.pick(.eraser)  // the eraser picked by key or toolbar: the button still goes back
        press(2)
        XCTAssertEqual(app.state.ink, .red)
        app.penSaid(pen(0.2, 0.2, 0, switches: 0xC2))
        app.penSaid(nil)  // lifted away with the button held, then back: still one press
        app.penSaid(pen(0.2, 0.2, 0, switches: 0xC2))
        XCTAssertEqual(app.state.ink, .eraser)
    }

    /// Sixteen short strokes side by side, from one edge of the tablet to the other, as the H640P's own bytes.
    func testStrokesStartAnywhereOnTheTablet() {
        for size in [NSSize(width: 600, height: 1131), NSSize(width: 1120, height: 700)] {
            app.window.setContentSize(size)
            app.root.layoutSubtreeIfNeeded()
            app.canvas.load([])
            for y in [0.0, 0.4] {
                for i in 0..<16 {
                    let from = Double(i) / 16
                    app.pen.onReport(pen(from, y, 0, switches: 0xC0))
                    for step in 0...8 { app.pen.onReport(pen(from + Double(step) / 128, y)) }
                    app.pen.onReport(pen(from + 1 / 16, y, 0, switches: 0xC0))
                }
            }
            let widths = app.canvas.strokes.map { $0.points[$0.points.count - 3] - $0.points[0] }
            print("strokes \(widths.count) of 32, \(widths.filter { $0 > size.width / 32 }.count) at full length")
            XCTAssertEqual(widths.filter { $0 > size.width / 32 }.count, 32, "\(size)")
        }
    }

    func testPenPressesTheToolbar() {
        XCTAssertEqual(app.state.ink, .black)
        let eraser = CGPoint(x: 0.5 + 72 / 1120.0, y: 0.5 + (380 - 46) / 700.0)  // the sixth button, in a 1120 by 760 window
        app.window.alphaValue = 0  // SwiftUI takes no presses in a window that was never on screen
        app.window.ignoresMouseEvents = true
        app.window.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        app.penSaid(pen(eraser.x, eraser.y))
        app.penSaid(pen(eraser.x, eraser.y, 0, switches: 0xC0))
        let end = Date().addingTimeInterval(1)
        while Date() < end, app.state.ink != .eraser {
            if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true) { NSApp.sendEvent(e) }
        }
        XCTAssertEqual(app.state.ink, .eraser)
        XCTAssertTrue(app.canvas.strokes.isEmpty)  // and leaves no ink under it
    }

    /// PHONE_BENCH=out.png swift test --filter testPhoneBench: an off-screen page a browser can draw on for 60 s.
    func testPhoneBench() throws {
        guard let out = ProcessInfo.processInfo.environment["PHONE_BENCH"] else { throw XCTSkip("needs a phone") }
        let bench = Doodle()
        bench.saves = false
        bench.server = PhoneServer(port: 48621, key: "bench")
        bench.build()
        bench.root.layoutSubtreeIfNeeded()
        if let saved = try? Data(contentsOf: URL(fileURLWithPath: out + ".json")) {
            bench.canvas.load(try JSONDecoder().decode([Stroke].self, from: saved))
        }
        bench.center()
        bench.server.start()
        let end = Date().addingTimeInterval(60)
        while Date() < end, !FileManager.default.fileExists(atPath: out + ".stop") {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            if let layer = bench.canvas.layer, let c = CGContext(data: nil, width: 1120, height: 760, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                let seen = bench.canvas.visibleRect  // what is on screen, finger dot included
                c.translateBy(x: 0, y: 760)
                c.scaleBy(x: 1, y: -1)
                c.translateBy(x: -seen.minX, y: -seen.minY)
                layer.render(in: c)
                try c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }?
                    .write(to: URL(fileURLWithPath: out + ".live.png"))
            }
            if let r = bench.canvas.contentRect { try bench.canvas.png(of: r)?.write(to: URL(fileURLWithPath: out)) }
        }
        print("phone strokes: \(bench.canvas.strokes.map { "\($0.ink.rawValue) \($0.points.count / 3) pts pressure=\($0.hasPressure)" })")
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
