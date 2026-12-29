import Foundation
import Network

/// Serves the drawing page to a phone on the same Wi-Fi or on a cable, and receives its strokes over a WebSocket.
/// Off until the phone button is first pressed. Only a phone that scanned the code (which holds the key) can draw.
final class PhoneServer {
    var onMessage: ([String: Any]) -> Void = { _ in }
    var onChange: () -> Void = {}
    private(set) var connected = false
    private(set) var failure: String?
    /// True when the phone is on a USB cable (iPhone Personal Hotspot's own network).
    private(set) var cable = false
    private let monitor = NWPathMonitor()

    /// Changes whenever the page does, so a phone holding an older page reloads itself.
    lazy var version = String((template() ?? "").utf8.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1) }, radix: 36)

    private var page: NWListener?
    private var socket: NWListener?
    private var phone: NWConnection?
    private let key: String
    private let port: UInt16
    private let local: Bool  // tests: this Mac only, so nothing on the network can reach them

    /// Fixed ports, so a page left open on the phone reconnects after a relaunch.
    init(port: UInt16 = 48611, key fixed: String? = nil, local: Bool = false) {
        self.port = port
        self.local = local
        if let fixed { key = fixed; return }
        let saved = UserDefaults.standard.string(forKey: "phoneKey")
        key = saved ?? (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        if saved == nil { UserDefaults.standard.set(key, forKey: "phoneKey") }
    }

    var url: String? {
        guard let host = Self.addresses.first, let port = page?.port, page?.state == .ready, socket?.state == .ready else { return nil }
        return "http://\(host):\(port)/\(key)"
    }

    func start() {
        guard page == nil else { return onChange() }
        monitor.pathUpdateHandler = { [weak self] _ in
            self?.send(["t": "hosts", "hosts": Self.addresses])  // a cable was plugged in or out
            self?.onChange()
        }
        monitor.start(queue: .main)
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = 1 << 20
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let socketParameters = NWParameters(tls: nil, tcp: tcp)
        socketParameters.serviceClass = .interactiveVideo
        socketParameters.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        page = listen(.tcp, port: port) { [weak self] in self?.servePage($0) }
        socket = listen(socketParameters, port: port + 1) { [weak self] in self?.accept($0) }
    }

    func send(_ message: [String: Any]) {
        guard connected, let phone, let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        let context = NWConnection.ContentContext(identifier: "text", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        phone.send(content: data, contentContext: context, completion: .contentProcessed { _ in })
    }

    private func listen(_ parameters: NWParameters, port: UInt16, _ handler: @escaping (NWConnection) -> Void) -> NWListener? {
        parameters.allowLocalEndpointReuse = true
        if local { parameters.requiredInterfaceType = .loopback }
        do {
            let listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port)!)
            listener.newConnectionHandler = handler
            listener.stateUpdateHandler = { [weak self] state in
                if case .failed(let error) = state {
                    self?.failure = error.localizedDescription
                    self?.page?.cancel()
                    self?.socket?.cancel()
                    self?.page = nil
                    self?.socket = nil
                } else if state == .ready { self?.failure = nil }
                self?.onChange()
            }
            listener.start(queue: .main)
            return listener
        } catch {
            failure = error.localizedDescription
            return nil
        }
    }

    // MARK: Page

    private func servePage(_ c: NWConnection) {
        c.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { c.cancel() }
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            guard let self, let data else { return c.cancel() }
            let path = String(decoding: data, as: UTF8.self).split(separator: " ").dropFirst().first.map(String.init) ?? ""
            var status = "404 Not Found", body = Data()
            if path == "/" + self.key, let html = self.html() {
                status = "200 OK"
                body = html
            }
            let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\n"
                + "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n"
            c.send(content: Data(head.utf8) + body, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
        }
    }

    private func template() -> String? {
        func read(_ name: String) -> String? {
            try? String(contentsOf: Files.resources.appendingPathComponent(name), encoding: .utf8)
        }
        guard let page = read("phone.html"), let script = read("freehand.js") else { return nil }
        return page.replacingOccurrences(of: "/*FREEHAND*/", with: script)
    }

    private func html() -> Data? {
        template().map {
            Data($0.replacingOccurrences(of: "__PORT__", with: "\(port + 1)")
                .replacingOccurrences(of: "__KEY__", with: key)
                .replacingOccurrences(of: "__VERSION__", with: version).utf8)
        }
    }

    // MARK: Socket

    private func accept(_ c: NWConnection) {
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c else { return }
            switch state {
            case .failed, .cancelled: self.drop(c)
            default: break
            }
        }
        c.start(queue: .main)
        receive(c)
    }

    private func receive(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, context, _, error in
            guard let self else { return }
            let ws = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            guard error == nil, let data, ws?.opcode != .close else {
                c.cancel()
                return self.drop(c)
            }
            if let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                if c === self.phone {
                    if let n = message["ping"] as? NSNumber { self.send(["t": "pong", "n": n]) }
                    self.onMessage(message)
                } else if message["key"] as? String == self.key {
                    let old = self.phone
                    self.phone = c
                    self.connected = true
                    self.cable = c.currentPath?.localEndpoint.map { "\($0)".contains(Self.cablePrefix) } ?? false
                    old?.cancel()
                    self.onChange()
                    self.onMessage(message)
                } else {
                    return c.cancel()
                }
            }
            self.receive(c)
        }
    }

    private func drop(_ c: NWConnection) {
        guard c === phone else { return }
        phone = nil
        connected = false
        onMessage(["t": "cancel"])
        onChange()
    }

    private static let cablePrefix = "172.20.10."

    /// This Mac's Wi-Fi, Ethernet and phone-cable addresses, never a VPN's. Wi-Fi first.
    static var addresses: [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        var found: [(name: String, ip: String)] = []
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let i = entry.pointee, name = String(cString: i.ifa_name)
            guard name.hasPrefix("en"), i.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING),
                  let a = i.ifa_addr, a.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            let ip = String(cString: host)
            if !ip.hasPrefix("169.254") { found.append((name, ip)) }
        }
        return (found.filter { $0.name == "en0" } + found.filter { $0.name != "en0" }).map(\.ip)
    }
}
