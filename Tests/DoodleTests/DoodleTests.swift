import AppKit
import XCTest
@testable import Doodle

final class DoodleTests: XCTestCase {
    private var app: Doodle!
    private let pad = CGSize(width: 453, height: 283)

    override func setUp() {
        Freehand.resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Resources").standardizedFileURL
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
        XCTAssertEqual(Doodle().state.size, 4)
    }

    func testTabletPressureWidensInk() {
        func width(_ pressure: Double) -> CGFloat {
            var s = Stroke(ink: .black, width: 10, hasPressure: true, points: [])
            for i in 0..<40 { s.points += [Double(i) * 5, 0, pressure] }
            return s.path.boundingBox.height
        }
        XCTAssertGreaterThan(width(0.9), width(0.2) * 1.5)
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
        XCTAssertTrue(s.hasPressure)
        XCTAssertEqual(s.points[2], 0.2, accuracy: 0.02)
        XCTAssertEqual(s.points[5], 0.8, accuracy: 0.02)
        XCTAssertEqual(s.points[3] - s.points[0], 40, accuracy: 0.5)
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
