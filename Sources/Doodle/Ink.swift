import AppKit
import JavaScriptCore

enum Ink: String, Codable, CaseIterable {
    case black, red, blue, green, eraser

    static let pens: [Ink] = [.black, .red, .blue, .green]

    var name: String { self == .eraser ? "Eraser" : rawValue.capitalized }
    var width: Double { self == .eraser ? 32 : 7 }

    func hex(dark: Bool) -> UInt32 {
        switch self {
        case .black: dark ? 0xF2F2F2 : 0x1A1A1A
        case .red: dark ? 0xFF6259 : 0xF0443A
        case .blue: dark ? 0x4C9DFF : 0x1F7BF2
        case .green: dark ? 0x3FCB72 : 0x22AD57
        case .eraser: dark ? 0x161616 : 0xFFFFFF  // the paper
        }
    }

    func color(dark: Bool) -> NSColor {
        let h = hex(dark: dark)
        return NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255,
                       blue: CGFloat(h & 255) / 255, alpha: 1)
    }
}

/// One pen-down to pen-up. `points` is flat [x, y, pressure, ...] in canvas coordinates.
struct Stroke: Codable {
    var ink: Ink
    var width: Double
    var hasPressure: Bool  // real pressure (tablet, Pencil); otherwise it is simulated from speed
    var points: [Double]

    var bounds: CGRect {
        var r = CGRect.null
        for i in stride(from: 0, to: points.count - 2, by: 3) {
            r = r.union(CGRect(x: points[i], y: points[i + 1], width: 0, height: 0))
        }
        return r.insetBy(dx: -width, dy: -width)
    }

    func path(finished: Bool) -> CGPath {
        Freehand.shared.path(points, width: width, hasPressure: hasPressure, finished: finished)
    }
}

/// Runs the perfect-freehand library (Resources/freehand.js), the same file the phone page uses.
final class Freehand {
    static let shared = Freehand()
    static var resources = Bundle.main.resourceURL!

    private let context = JSContext()!
    private let outline: JSValue

    private init() {
        let url = Freehand.resources.appendingPathComponent("freehand.js")
        context.evaluateScript(try! String(contentsOf: url, encoding: .utf8))
        outline = context.objectForKeyedSubscript("inkOutline")
    }

    func path(_ points: [Double], width: Double, hasPressure: Bool, finished: Bool) -> CGPath {
        let path = CGMutablePath()
        let js = context.jsGlobalContextRef
        guard let input = JSObjectMakeTypedArray(js, kJSTypedArrayTypeFloat64Array, points.count, nil),
              let bytes = JSObjectGetTypedArrayBytesPtr(js, input, nil) else { return path }
        points.withUnsafeBytes { bytes.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        guard let result = outline.call(withArguments: [JSValue(jsValueRef: input, in: context)!, width, !hasPressure, finished]),
              let object = JSValueToObject(js, result.jsValueRef, nil),
              let out = JSObjectGetTypedArrayBytesPtr(js, object, nil) else { return path }
        let count = JSObjectGetTypedArrayLength(js, object, nil) / 2
        guard count > 2 else { return path }
        let xy = out.assumingMemoryBound(to: Double.self)
        func p(_ i: Int) -> CGPoint { CGPoint(x: xy[2 * (i % count)], y: xy[2 * (i % count) + 1]) }
        func mid(_ i: Int) -> CGPoint { CGPoint(x: (p(i).x + p(i + 1).x) / 2, y: (p(i).y + p(i + 1).y) / 2) }
        path.move(to: mid(0))
        for i in 1...count { path.addQuadCurve(to: mid(i), control: p(i)) }
        path.closeSubpath()
        return path
    }
}
