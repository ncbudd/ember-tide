import Foundation
import XCTest
@testable import EmberKit

func fixture(_ name: String) throws -> Data {
    let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"),
                            "no fixture \(name).json")
    return try Data(contentsOf: url)
}

/// A transport that answers from a script instead of the network, and remembers what was asked.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    typealias Answer = (URLRequest) throws -> (Int, String)
    private let lock = NSLock()
    private var handler: Answer
    private(set) var requests: [URLRequest] = []

    init(_ handler: @escaping Answer) { self.handler = handler }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let h = lock.withLock { () -> Answer in
            requests.append(request)
            return handler
        }
        let (status, body) = try h(request)
        let http = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (Data(body.utf8), http)
    }

    var asked: [String] {
        lock.lock(); defer { lock.unlock() }
        return requests.map { "\($0.httpMethod ?? "GET") \($0.url?.absoluteString ?? "")" }
    }
}

func makeSession(server: String = "https://sleep.example.com", token: String = "tok") -> Session {
    let s = Session(plain: MemoryStore(), secret: MemoryStore())
    s.server = server
    s.token = token
    return s
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}
