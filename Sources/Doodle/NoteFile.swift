import Foundation

enum Files {
    static var resources = Bundle.main.resourceURL!
    static var page = resources.appendingPathComponent("page")
    /// The app's own folder: the scratch page, the library and copies of drawings from before Excalidraw.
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

    /// Only a doodle replaces a doodle. The last version drawn before Excalidraw is kept once, since that app cannot open the new file.
    static func write(_ text: String, to url: URL) throws {
        guard text.contains(open), let old = read(url) else { throw CocoaError(.fileWriteNoPermission) }
        if old.hasPrefix("[{") {
            let folder = Files.own.appendingPathComponent("Before Excalidraw"), copy = folder.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.copyItem(at: url, to: copy) }
        }
        try text.write(to: url, atomically: false, encoding: .utf8)  // in place, so the note sees an edit
    }
}
