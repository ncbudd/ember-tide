import Foundation

/// The live snapshot: a WebSocket that the server pushes every change through, and, while that is down, asking every
/// few seconds instead. Runs only while the app is on screen (`start` / `stop`).
@MainActor
public final class LiveConnection {
    public var onSnapshot: ((Snapshot) -> Void)?
    public var onConnected: ((Bool) -> Void)?

    private let api: APIClient
    private let session: Session
    private let transport: URLSessionTransport
    private var loop: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var pollIndex = 0

    static let pollDelays: [TimeInterval] = [4, 8, 15, 30]
    static let pingEvery: TimeInterval = 25

    public init(api: APIClient, session: Session, transport: URLSessionTransport) {
        self.api = api
        self.session = session
        self.transport = transport
    }

    public var running: Bool { loop != nil }

    /// Fetches a fresh snapshot, then keeps the live connection up until `stop`.
    public func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in await self?.run() }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        onConnected?(false)
    }

    /// One fresh snapshot, right now.
    public func refresh() async {
        if let s = try? await api.get("/api/snapshot", as: Snapshot.self) { onSnapshot?(s) }
    }

    /// How long to wait before the next try: 3 s, 6 s, 12 s, 24 s, then 30 s.
    static func retryDelay(afterFailures fails: Int) -> TimeInterval {
        min(30, 3 * pow(2, Double(min(max(fails, 1) - 1, 4))))
    }

    private func run() async {
        await refresh()
        var fails = 0
        while !Task.isCancelled {
            let opened = await connectOnce()
            if Task.isCancelled { return }
            onConnected?(false)
            fails = opened ? 1 : fails + 1
            if opened { pollIndex = 0 }
            // ask for snapshots meanwhile, and try the socket again a little later each time it fails
            let retryAt = Date().addingTimeInterval(LiveConnection.retryDelay(afterFailures: fails))
            while !Task.isCancelled {
                let left = retryAt.timeIntervalSinceNow
                if left <= 0 { break }
                let wait = min(LiveConnection.pollDelays[pollIndex], left)
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                if Task.isCancelled { return }
                if retryAt.timeIntervalSinceNow > 0 || wait >= LiveConnection.pollDelays[pollIndex] {
                    if let s = try? await api.get("/api/snapshot", as: Snapshot.self) {
                        onSnapshot?(s)
                        pollIndex = 0
                    } else {
                        pollIndex = min(pollIndex + 1, LiveConnection.pollDelays.count - 1)
                    }
                }
            }
        }
    }

    private struct Ticket: Decodable { let ticket: String }

    /// One connection, from ticket to close. True if it had opened (at least one snapshot arrived).
    private func connectOnce() async -> Bool {
        var opened = false
        do {
            // a fresh single-use ticket for every connection, so the session itself never goes in a URL
            let ticket = try await api.post("/api/live/ticket", as: Ticket.self).ticket
            var base = await api.activeBase
            if base.isEmpty { base = session.server }
            guard var parts = URLComponents(string: base + "/api/live") else { return false }
            parts.scheme = parts.scheme == "https" ? "wss" : "ws"
            parts.queryItems = [URLQueryItem(name: "ticket", value: ticket)]
            guard let url = parts.url else { return false }
            let task = transport.webSocket(with: url)
            socket = task
            task.resume()
            // a socket can die without saying so (the phone changed network): a ping that gets no answer ends it
            let pinger = Task { [weak task] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64(LiveConnection.pingEvery * 1_000_000_000))
                    guard !Task.isCancelled, let task else { return }
                    task.sendPing { error in if error != nil { task.cancel(with: .abnormalClosure, reason: nil) } }
                }
            }
            defer { pinger.cancel() }
            while !Task.isCancelled {
                let message = try await task.receive()
                let data: Data
                switch message {
                case .string(let s): data = Data(s.utf8)
                case .data(let d): data = d
                @unknown default: continue
                }
                if !opened {
                    opened = true
                    pollIndex = 0
                    onConnected?(true)
                }
                if let s = try? EmberJSON.decode(Snapshot.self, from: data) { onSnapshot?(s) }
            }
        } catch {
            // the ticket request reports a session that has ended by itself (401); anything else is tried again
        }
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        return opened
    }
}
