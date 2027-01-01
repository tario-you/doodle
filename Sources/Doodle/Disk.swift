import AppKit

/// Writes drawings away from the pen. The pen is read on the app's main thread, so nothing there may wait for a file: on
/// 2027-01-01 a page of 1,200 lines was searched, built and written there after every line, 6 MB each time.
final class Disk {
    private let queue = DispatchQueue(label: "local.doodle.disk")
    private var waiting: (url: URL, write: () throws -> Void)?
    private var first = 0.0, turn = 0
    private var lines = Lines()  // only on the queue
    var failed: (any Error) -> Void = { _ in }, missing: (URL) -> Void = { _ in }

    /// A whole drawing.
    func put(_ text: String, to url: URL) { queue.async { [self] in later(url) { try NoteFile.save(text, to: url) } } }

    /// Pen lines of a drawing, new or changed. Nothing is written for them alone.
    func give(_ message: [String: Any], of url: URL) {
        queue.async { [self] in
            if let waiting, waiting.url != url { write() }  // the lines of the drawing before this one, while they are still here
            lines.take(message, url)
        }
    }

    /// A drawing of the pen lines given. One that is not here is never left out of the file: the page sends the drawing whole.
    func put(_ message: [String: Any], to url: URL) {
        queue.async { [self] in
            guard lines.arrange(message, url) else { return DispatchQueue.main.async { [missing] in missing(url) } }
            later(url) { [self] in try NoteFile.save(lines.file, to: url) }
        }
    }

    /// Everything given so far is in its file once this returns. Before the app goes or reads a drawing.
    func finish() { queue.sync { write() } }
    func soon() { queue.async { [self] in write() } }

    /// Once the pen rests for a second and a half, and at most five after the first line that is not in the file.
    private func later(_ url: URL, _ work: @escaping () throws -> Void) {
        if let waiting, waiting.url != url { write() }
        let now = ProcessInfo.processInfo.systemUptime
        if waiting == nil { first = now }
        waiting = (url, work)
        turn += 1
        queue.asyncAfter(deadline: .now() + max(0, min(1.5, first + 5 - now))) { [self, turn] in if turn == self.turn { write() } }
    }

    private func write() {
        guard let work = waiting?.write else { return }
        waiting = nil
        do { try work() } catch { DispatchQueue.main.async { [failed] in failed(error) } }
    }
}

/// A drawing of pen lines in pieces. The page gives each line once, as a picture and as the scene's JSON, and then only the order.
struct Lines {
    private var url: URL?, parts: [Substring: (picture: String, scene: String)] = [:]
    private var order: [Substring] = [], head = "", middle = "", end = ""

    mutating func take(_ m: [String: Any], _ to: URL) {
        if m["fresh"] as? Bool == true || url != to { parts = [:] }
        url = to
        for (id, part) in m["parts"] as? [String: [String]] ?? [:] where part.count == 2 { parts[Substring(id)] = (part[0], part[1]) }
    }

    mutating func arrange(_ m: [String: Any], _ to: URL) -> Bool {
        let order = (m["order"] as? String ?? "").split(separator: "\n")
        guard url == to, !order.isEmpty, order.allSatisfy({ parts[$0] != nil }) else { return false }
        self.order = order
        (head, middle, end) = (m["head"] as? String ?? "", m["middle"] as? String ?? "", m["end"] as? String ?? "")
        return true
    }

    var file: String {
        let all = order.compactMap { parts[$0] }
        var text = head
        text.reserveCapacity(all.reduce(4096) { $0 + $1.picture.utf8.count + $1.scene.utf8.count + 1 })
        for part in all { text += part.picture }
        text += middle
        for (i, part) in all.enumerated() { text += i == 0 ? part.scene : "," + part.scene }
        return text + end
    }
}
