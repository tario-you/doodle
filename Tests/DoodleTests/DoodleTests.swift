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

    func testTabletPressureWidensInk() {
        func width(_ pressure: Double) -> CGFloat {
            var s = Stroke(ink: .black, width: 10, hasPressure: true, points: [])
            for i in 0..<40 { s.points += [Double(i) * 5, 0, pressure] }
            return s.path(finished: true).boundingBox.height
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
            if let r = bench.canvas.contentRect { try bench.canvas.png(of: r)?.write(to: URL(fileURLWithPath: out)) }
        }
        print("phone strokes: \(bench.canvas.strokes.map { "\($0.ink.rawValue) \($0.points.count / 3) pts pressure=\($0.hasPressure)" })")
    }
}
