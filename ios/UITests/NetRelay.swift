import Network
import XCTest

/// The network between the app and the test server, in the test's hands: everything goes through as it is, except what
/// a rule holds up or drops. `cut` ends what is open at that moment, the live connection too.
final class NetRelay: @unchecked Sendable {
    enum Way { case pass, hold, drop }

    private let queue = DispatchQueue(label: "net-relay")
    private let listener: NWListener
    private let host: NWEndpoint.Host
    private let to: NWEndpoint.Port
    private var asked: [String] = []
    private var open: [NWConnection] = []
    private var held: [(NWConnection, Data)] = []
    private var way: (String) -> Way = { _ in .pass }

    /// What to do with a request, given as "POST /api/people/p1/adjust".
    var rule: (String) -> Way {
        get { queue.sync { way } }
        set { queue.sync { way = newValue } }
    }
    var port: UInt16 { listener.port?.rawValue ?? 0 }

    init(to address: String) throws {
        let parts = address.split(separator: ":")
        host = NWEndpoint.Host(String(parts[0]))
        to = try XCTUnwrap(NWEndpoint.Port(String(parts[1])))
        listener = try NWListener(using: .tcp, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] c in
            guard let self else { return c.cancel() }
            self.open.append(c)
            c.start(queue: self.queue)
            self.read(c, Data())
        }
        listener.start(queue: queue)
        XCTAssertEqual(ready.wait(timeout: .now() + 10), .success, "the relay is listening")
    }

    func stop() { listener.cancel() }

    /// How many requests so far start like this.
    func count(_ start: String) -> Int { queue.sync { asked.filter { $0.hasPrefix(start) }.count } }

    /// Let go of what was held up: on to the server, or cut off.
    func release(cut: Bool = false) {
        queue.sync {
            for (c, bytes) in held { if cut { c.cancel() } else { pass(c, bytes) } }
            held = []
        }
    }

    /// Every connection that is open now ends; what the app asks for next goes by the rule.
    func cut() {
        queue.sync {
            for c in open { c.cancel() }
            open = []
            held = []
        }
    }

    /// The first bytes of a connection, until its request line and headers are complete.
    private func read(_ c: NWConnection, _ before: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return c.cancel() }
            let bytes = before + (data ?? Data())
            guard let end = bytes.range(of: Data("\r\n\r\n".utf8)) else {
                // 0x16 begins an encrypted connection, which the test server does not speak
                if done || error != nil || bytes.first == 0x16 { c.cancel() } else { self.read(c, bytes) }
                return
            }
            var head = String(decoding: bytes[..<end.lowerBound], as: UTF8.self)
            let what = head.split(separator: " ", maxSplits: 2).prefix(2).joined(separator: " ")
            // one request for each connection, so that a rule sees every one of them
            head = head.replacingOccurrences(of: "\r\nConnection: keep-alive", with: "\r\nConnection: close", options: .caseInsensitive)
            let request = Data(head.utf8) + bytes[end.lowerBound...]
            self.asked.append(what)
            switch self.way(what) {
            case .pass: self.pass(c, request)
            case .hold: self.held.append((c, request))
            case .drop: c.cancel()
            }
        }
    }

    private func pass(_ c: NWConnection, _ first: Data) {
        let server = NWConnection(host: host, port: to, using: .tcp)
        server.start(queue: queue)
        server.send(content: first, completion: .contentProcessed { _ in })
        pipe(c, server)
        pipe(server, c)
    }

    private func pipe(_ a: NWConnection, _ b: NWConnection) {
        a.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
            let over = done || error != nil
            b.send(content: data, completion: .contentProcessed { _ in
                if over { a.cancel(); b.cancel() } else { self.pipe(a, b) }
            })
        }
    }
}
