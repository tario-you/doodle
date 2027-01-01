import Foundation

enum Files {
    static var resources = Bundle.main.resourceURL!
    static var page = resources.appendingPathComponent("page")
    /// The app's own folder: the scratch page, the library and copies of drawings from before Excalidraw.
    static var scratch: URL { own.appendingPathComponent("page.svg") }
    static var own = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Doodle")
}

/// A doodle inside a note: an ordinary SVG picture that also carries its scene, so Doodle can open it again.
enum NoteFile {
    private static let open = "<metadata id=\"doodle\">", close = "</metadata>"

    /// The scene, as JSON. nil unless the file is a doodle, so a link can never make Doodle write over anything else.
    static func read(_ url: URL) -> String? {
        guard url.isFileURL, url.pathExtension.lowercased() == "svg",
              let text = try? String(contentsOf: url, encoding: .utf8),
              let a = text.range(of: open), let b = text.range(of: close, range: a.upperBound..<text.endIndex) else { return nil }
        return String(text[a.upperBound..<b.lowerBound])
    }

    /// A drawing to its note, or to the scratch page, which Doodle makes itself.
    static func save(_ text: String, to url: URL) throws {
        if url == Files.scratch, read(url) == nil {
            try FileManager.default.createDirectory(at: Files.own, withIntermediateDirectories: true)
            return try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try write(text, to: url)
    }

    /// Only a doodle replaces a doodle. The last version drawn before Excalidraw is kept once, since that app cannot open the new file.
    static func write(_ text: String, to url: URL) throws {
        // The bytes are searched from the end, where the scene is: in a full drawing 5 MB of picture stand before it.
        let mark = Data(open.utf8)
        guard url.pathExtension.lowercased() == "svg", Data(text.utf8).range(of: mark, options: .backwards) != nil, let old = try? Data(contentsOf: url),
              let at = old.range(of: mark, options: .backwards)?.upperBound, old.range(of: Data(close.utf8), options: .backwards) != nil else { throw CocoaError(.fileWriteNoPermission) }
        if old[at...].starts(with: Data("[{".utf8)) {
            let folder = Files.own.appendingPathComponent("Before Excalidraw"), copy = folder.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.copyItem(at: url, to: copy) }
        }
        try text.write(to: url, atomically: false, encoding: .utf8)  // in place, so the note sees an edit
    }
}
