import AppKit
import JavaScriptCore

enum Ink: String, Codable, CaseIterable {
    case black, red, blue, green, eraser

    static let pens: [Ink] = [.black, .red, .blue, .green]

    var name: String { self == .eraser ? "Eraser" : rawValue.capitalized }
    /// Line widths to choose from, in page units: a line keeps its width at any zoom, on the Mac and the phone.
    static let sizes: [Double] = [0.8, 1.2, 2.5, 5]
    static let defaultSize = 1.2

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
    var id = 0  // for this session only
    var ink: Ink
    var width: Double
    var hasPressure: Bool  // drawn by a version whose pen lines followed the pressure
    var points: [Double]

    enum CodingKeys: String, CodingKey { case ink, width, hasPressure, points }

    var bounds: CGRect {
        guard points.count >= 3 else { return .null }
        var x0 = points[0], x1 = x0, y0 = points[1], y1 = y0
        for i in stride(from: 3, to: points.count - 2, by: 3) {
            x0 = min(x0, points[i]); x1 = max(x1, points[i])
            y0 = min(y0, points[i + 1]); y1 = max(y1, points[i + 1])
        }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0).insetBy(dx: -width, dy: -width)
    }

    /// One width throughout. Lines that followed the pressure came out at about three quarters of their set width.
    var lineWidth: Double { hasPressure ? width * 0.75 : width }
    var path: CGPath { Freehand.shared.path(outline) }
    var outline: [Double] { Freehand.shared.outline(points, width: lineWidth) }

    /// Painted eraser marks from the first version are paper, not ink, so they are never touched.
    func isTouched(at p: CGPoint, radius: Double) -> Bool {
        guard ink != .eraser else { return false }
        let reach = radius + width / 2, px = Double(p.x), py = Double(p.y)
        var ax = points[0], ay = points[1]
        if hypot(ax - px, ay - py) <= reach { return true }
        for i in stride(from: 3, to: points.count - 2, by: 3) {
            let bx = points[i], by = points[i + 1], dx = bx - ax, dy = by - ay, l = dx * dx + dy * dy
            let t = l == 0 ? 0 : min(max(((px - ax) * dx + (py - ay) * dy) / l, 0), 1)
            if hypot(ax + t * dx - px, ay + t * dy - py) <= reach { return true }
            (ax, ay) = (bx, by)
        }
        return false
    }
}

/// Runs the perfect-freehand library (Resources/freehand.js), the same file the phone page uses.
final class Freehand {
    static let shared = Freehand()
    static var resources = Bundle.main.resourceURL!

    private let context = JSContext()!
    private let inkOutline: JSValue

    private init() {
        let url = Freehand.resources.appendingPathComponent("freehand.js")
        context.evaluateScript(try! String(contentsOf: url, encoding: .utf8))
        inkOutline = context.objectForKeyedSubscript("inkOutline")
    }

    /// The flat outline [x, y, ...] of a stroke, one width throughout however hard the pen was pressed.
    func outline(_ points: [Double], width: Double) -> [Double] {
        let js = context.jsGlobalContextRef
        guard let input = JSObjectMakeTypedArray(js, kJSTypedArrayTypeFloat64Array, points.count, nil),
              let bytes = JSObjectGetTypedArrayBytesPtr(js, input, nil) else { return [] }
        points.withUnsafeBytes { bytes.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        guard let result = inkOutline.call(withArguments: [JSValue(jsValueRef: input, in: context)!, width, true]),
              let object = JSValueToObject(js, result.jsValueRef, nil),
              let out = JSObjectGetTypedArrayBytesPtr(js, object, nil) else { return [] }
        return Array(UnsafeBufferPointer(start: out.assumingMemoryBound(to: Double.self), count: JSObjectGetTypedArrayLength(js, object, nil)))
    }

    func path(_ xy: [Double]) -> CGPath {
        let path = CGMutablePath(), count = xy.count / 2
        guard count > 2 else { return path }
        func p(_ i: Int) -> CGPoint { CGPoint(x: xy[2 * (i % count)], y: xy[2 * (i % count) + 1]) }
        func mid(_ i: Int) -> CGPoint { CGPoint(x: (p(i).x + p(i + 1).x) / 2, y: (p(i).y + p(i + 1).y) / 2) }
        path.move(to: mid(0))
        for i in 1...count { path.addQuadCurve(to: mid(i), control: p(i)) }
        path.closeSubpath()
        return path
    }
}
