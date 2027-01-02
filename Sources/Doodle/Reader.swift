import AppKit
import FoundationModels
import Vision

/// Reads lines of handwriting with the Mac's own text recognition; nothing leaves the Mac. The lines are drawn and read several
/// times with thinner, thicker and larger pens, since a reading that holds for all of them is far more often right.
enum Reader {
    typealias Line = [[[Double]]]  // strokes of [x, y]
    struct Ask: Decodable { var line: String, options: [String] }

    /// What the page asks for and its answer, as JSON. None of it is done on the main thread, so the pen goes on meanwhile.
    static func answer(_ name: String, _ text: String) async -> String {
        func asked<T: Decodable>(_: T.Type) -> [T] { (try? JSONDecoder().decode([T].self, from: Data(text.utf8))) ?? [] }
        let answer: [Any] = name == "read" ? await read(asked(Line.self)) : await choose(asked(Ask.self)).map { $0 ?? "" }
        return (try? JSONSerialization.data(withJSONObject: answer)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    /// Short words the dictionary lacks.
    private static let known: Set<String> = ["u", "ur", "yk", "idk", "rn", "tbh", "lol", "btw", "ai", "saas", "b2b", "b2c", "i.e", "e.g", "etc", "vs", "bc"]
    /// What a word with a hyphen may start with when it is short, so that "nom-original" is none.
    private static let starts: Set<String> = ["non", "pre", "re", "co", "un", "de", "sub", "mid", "bi", "tri", "all", "one", "two", "six", "ten", "low", "big", "top", "old", "new", "off", "add", "end", "to", "by", "up", "in", "e", "x"]

    /// For each line its readings, each a list of words: the text, from where to where it is, how sure, whether it is a word, and
    /// if not, the words it may be a slip of.
    static func read(_ lines: [Line]) async -> [[[[String: Any]]]] {
        var seen: [String: Bool] = [:]
        func isWord(_ text: String) -> Bool {
            if let known = seen[text] { return known }
            let parts = text.split { !$0.isLetter && !$0.isNumber && !"'’.".contains($0) }.map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
            let right = !parts.isEmpty && (parts.count < 2 || parts[0].count > 3 || starts.contains(parts[0].lowercased())) && parts.allSatisfy { part in
                known.contains(part.lowercased()) || ["a", "i"].contains(part.lowercased()) || part.count > 1 && part.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" }
                    && NSSpellChecker.shared.checkSpelling(of: part.lowercased(), startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).length == 0
            }
            seen[text] = right
            return right
        }
        var slips: [String: [String]] = [:]  // the slow part, so by word, whatever stands around it
        func guesses(_ text: String) -> [String] {
            let bare = text.trimmingCharacters(in: CharacterSet.letters.inverted)
            guard bare.count > 2, bare.allSatisfy(\.isLetter), let at = text.range(of: bare) else { return [] }
            let word = bare.dropFirst().contains(where: \.isUppercase) ? bare.lowercased() : bare
            let some = slips[word] ?? NSSpellChecker.shared.guesses(forWordRange: NSRange(location: 0, length: word.utf16.count), in: word, language: "en", inSpellDocumentWithTag: 0) ?? []
            slips[word] = some
            return some.filter { !$0.contains(" ") && abs($0.count - bare.count) < 3 }.prefix(4).map { text.replacingCharacters(in: at, with: $0) }
        }
        func told(_ line: [Word]) -> [[String: Any]] {
            // A last l written apart, as in "nove l", is read as a word of its own. Both ways are told.
            let whole = line + zip(line, line.dropFirst()).compactMap { a, b in
                ["1", "l", "I", "|"].contains(b.text) && b.from - a.to < 2 * (a.to - a.from) / Double(max(a.text.count, 1)) + (a.to - a.from) && isWord(a.text + "l")
                    ? Word(text: a.text + "l", from: a.from, to: b.to, sure: a.sure * 2) : nil
            }
            return whole.map { w in
                let word = isWord(w.text)
                return ["text": w.text, "from": w.from, "to": w.to, "sure": w.sure, "word": word, "slips": word ? [] : guesses(w.text)]
            }
        }
        // A few lines to a picture: one request then reads them all. Words are looked up while the next pictures are read.
        let sheets = stride(from: 0, to: lines.count, by: 10).map { Array($0..<min($0 + 10, lines.count)) }
        let ways = [(48.0, 0.11), (32, 0.14), (48, 0.17), (64, 0.09), (40, 0.12)]
        return await withTaskGroup(of: (Int, [(Int, [Word])]).self) { group in
            var jobs = sheets.flatMap { sheet in ways.indices.map { (sheet, $0) } }[...]
            func start() {
                guard let (sheet, way) = jobs.popFirst() else { return }
                group.addTask(priority: .userInitiated) { (way, await readings(sheet.map { ($0, lines[$0]) }, tall: ways[way].0, pen: ways[way].1)) }
            }
            for _ in 0..<5 { start() }
            var all = [[[[[String: Any]]]]](repeating: .init(repeating: [], count: ways.count), count: lines.count)
            for await (way, some) in group {
                start()
                for (line, words) in some { all[line][way].append(told(words)) }
            }
            return all.map { $0.flatMap { $0 } }
        }
    }

    /// Which of a few readings makes sense in a line, by the Mac's own language model. It can only pick one of them, so it adds
    /// no word of its own. Without Apple Intelligence there is no answer.
    static func choose(_ asks: [Ask]) async -> [String?] {
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        guard case .available = model.availability else { return asks.map { _ in nil } }
        return await withTaskGroup(of: (Int, String?).self) { group in
            for (i, ask) in asks.prefix(40).enumerated() {
                group.addTask {
                    guard let schema = try? GenerationSchema(root: DynamicGenerationSchema(name: "Word", anyOf: ask.options), dependencies: []) else { return (i, nil) }
                    let session = LanguageModelSession(model: model, instructions: "You fill the gap ___ in a line of someone's notes with the option that makes the most sense there.")
                    let answer = try? await session.respond(to: "Line: \(ask.line)\nOptions: \(ask.options.joined(separator: " | "))", schema: schema, options: GenerationOptions(sampling: .greedy))
                    return (i, try? answer?.content.value(String.self))
                }
            }
            var picked = [String?](repeating: nil, count: asks.count)
            for await (i, word) in group { picked[i] = word }
            return picked
        }
    }

    private struct Word { var text: String, from: Double, to: Double, sure: Double }

    private static func readings(_ lines: [(Int, Line)], tall: Double, pen: Double) async -> [(Int, [Word])] {
        struct Place { var line = 0, strokes: Line = [], left = 0.0, top = 0.0, scale = 1.0, y = 0.0, height = 0.0 }
        var places: [Place] = [], y = tall, width = 0.0
        for (i, strokes) in lines {
            let points = strokes.flatMap { $0 }, xs = points.map { $0[0] }, ys = points.map { $0[1] }
            guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { continue }
            let heights = strokes.map { s in s.map { $0[1] }.max()! - s.map { $0[1] }.min()! }.sorted()
            let scale = min(tall / max(heights[min(heights.count - 1, heights.count * 65 / 100)], 1), 3000 / max(right - left, 1), 6 * tall / max(bottom - top, 1))
            places.append(Place(line: i, strokes: strokes, left: left, top: top, scale: scale, y: y, height: (bottom - top) * scale))
            y += (bottom - top) * scale + 1.5 * tall
            width = max(width, (right - left) * scale + 2 * tall)
        }
        guard !places.isEmpty, let canvas = CGContext(data: nil, width: Int(width), height: Int(y), bitsPerComponent: 8, bytesPerRow: 0,
                                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return [] }
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        canvas.setLineWidth(tall * pen)
        canvas.setLineCap(.round)
        canvas.setLineJoin(.round)
        for p in places {
            for s in p.strokes {
                canvas.addLines(between: s.map { CGPoint(x: ($0[0] - p.left) * p.scale + tall, y: Double(canvas.height) - ($0[1] - p.top) * p.scale - p.y) })
                canvas.strokePath()
            }
        }
        // The older VNRecognizeTextRequest reads one picture at a time, however many are asked for.
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = [Locale.Language(identifier: "en-US")]
        request.minimumTextHeightFraction = 0
        request.customWords = Array(known)
        guard let image = canvas.makeImage(), let results = try? await request.perform(on: image) else { return [] }
        return results.flatMap { result -> [(Int, [Word])] in
            let middle = (1 - result.boundingBox.cgRect.midY) * Double(canvas.height)
            guard let p = places.min(by: { abs($0.y + $0.height / 2 - middle) < abs($1.y + $1.height / 2 - middle) }) else { return [] }
            return result.topCandidates(6).enumerated().map { rank, line in
                (p.line, line.string.split(separator: " ").compactMap { word in
                    guard let box = line.boundingBox(for: word.startIndex..<word.endIndex)?.boundingBox.cgRect else { return nil }
                    func x(_ v: Double) -> Double { (v * Double(canvas.width) - tall) / p.scale + p.left }
                    return Word(text: String(word), from: x(box.minX), to: x(box.maxX), sure: Double(line.confidence) / Double(rank + 1))
                })
            }
        }
    }
}
