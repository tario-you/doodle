import Foundation

/// A doodle inside a note: an ordinary SVG picture that also carries its strokes, so Doodle can open it again.
enum NoteFile {
    private static let open = "<metadata id=\"doodle\">", close = "</metadata>"

    /// nil unless the file is a doodle, so a link can never make Doodle write over anything else.
    static func read(_ url: URL) -> [Stroke]? {
        guard url.isFileURL, url.pathExtension.lowercased() == "svg",
              let text = try? String(contentsOf: url, encoding: .utf8),
              let a = text.range(of: open), let b = text.range(of: close, range: a.upperBound..<text.endIndex) else { return nil }
        return try? JSONDecoder().decode([Stroke].self, from: Data(text[a.upperBound..<b.lowerBound].utf8))
    }

    static func write(_ strokes: [Stroke], to url: URL) throws {
        try svg(strokes).write(to: url, atomically: false, encoding: .utf8)  // in place, so the note sees an edit
    }

    static func svg(_ strokes: [Stroke]) throws -> String {
        func n(_ v: Double) -> String {
            let s = String(format: "%.1f", v)
            return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
        }
        let box = strokes.reduce(CGRect.null) { $0.union($1.bounds) }
        let r = box.isNull ? CGRect(x: 0, y: 0, width: 640, height: 160) : box.insetBy(dx: -8, dy: -8).integral
        var out = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(Int(r.width))\" height=\"\(Int(r.height))\" "
            + "viewBox=\"0 0 \(Int(r.width)) \(Int(r.height))\">\n<style>"
        for dark in [false, true] {
            let rules = Ink.allCases.map { String(format: ".%@{fill:#%06x}", $0.rawValue, $0.hex(dark: dark)) }.joined()
            out += dark ? "@media(prefers-color-scheme:dark){\(rules)}" : rules
        }
        out += "</style>\n"
        for s in strokes {
            let o = s.outline, c = o.count / 2
            guard c > 2 else { continue }
            func x(_ i: Int) -> Double { o[2 * (i % c)] - r.minX }
            func y(_ i: Int) -> Double { o[2 * (i % c) + 1] - r.minY }
            var d = "M\(n((x(0) + x(1)) / 2)) \(n((y(0) + y(1)) / 2))"
            for i in 1...c { d += "Q\(n(x(i))) \(n(y(i))) \(n((x(i) + x(i + 1)) / 2)) \(n((y(i) + y(i + 1)) / 2))" }
            out += "<path class=\"\(s.ink.rawValue)\" d=\"\(d)Z\"/>\n"
        }
        let slim = strokes.map { s in
            var s = s
            s.points = s.points.map { ($0 * 100).rounded() / 100 }
            return s
        }
        return out + open + String(decoding: try JSONEncoder().encode(slim), as: UTF8.self) + close + "\n</svg>\n"
    }
}
