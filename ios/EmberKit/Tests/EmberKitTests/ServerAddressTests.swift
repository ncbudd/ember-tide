import XCTest
@testable import EmberKit

final class ServerAddressTests: XCTestCase {
    private func tries(_ typed: String) throws -> [String] { try ServerAddress.plan(for: typed).tries }

    func testHomeAddressWithoutSchemeTriesBothWays() throws {
        XCTAssertEqual(try tries("192.168.1.20:8790"), ["https://192.168.1.20:8790", "http://192.168.1.20:8790"])
        XCTAssertEqual(try tries(" 192.168.1.20:8790/ "), ["https://192.168.1.20:8790", "http://192.168.1.20:8790"])
    }

    func testHomeAddressWithoutPortAlsoTriesTheUsualPort() throws {
        XCTAssertEqual(try tries("192.168.1.20"), ["https://192.168.1.20", "http://192.168.1.20", "http://192.168.1.20:8790"])
        XCTAssertEqual(try tries("bedroom.local"), ["https://bedroom.local", "http://bedroom.local", "http://bedroom.local:8790"])
        XCTAssertEqual(try tries("http://10.0.0.5"), ["http://10.0.0.5", "http://10.0.0.5:8790"])
    }

    func testHomeAddressTypedWithHTTPSFallsBackToPlain() throws {
        XCTAssertEqual(try tries("https://192.168.1.20:8790"), ["https://192.168.1.20:8790", "http://192.168.1.20:8790"])
    }

    func testOutsideAddresses() throws {
        XCTAssertEqual(try tries("sleep.example.com"), ["https://sleep.example.com"])
        XCTAssertEqual(try tries("https://sleep.example.com/"), ["https://sleep.example.com"])
        XCTAssertEqual(try tries("https://sleep.example.com:8443"), ["https://sleep.example.com:8443"])
        XCTAssertThrowsError(try tries("http://sleep.example.com")) { XCTAssertEqual($0 as? ServerAddress.Problem, .needsHTTPS) }
    }

    func testAPastedInviteLinkKeepsOnlyTheServer() throws {
        XCTAssertEqual(try tries("https://sleep.example.com/join?code=abc#x"), ["https://sleep.example.com"])
        XCTAssertEqual(try tries("http://192.168.1.20:8790/join?code=abc"), ["http://192.168.1.20:8790"])
    }

    func testNotAnAddress() {
        XCTAssertThrowsError(try tries("")) { XCTAssertEqual($0 as? ServerAddress.Problem, .empty) }
        XCTAssertThrowsError(try tries("   ")) { XCTAssertEqual($0 as? ServerAddress.Problem, .empty) }
        XCTAssertThrowsError(try tries("my server")) { XCTAssertEqual($0 as? ServerAddress.Problem, .notAnAddress) }
        XCTAssertThrowsError(try tries("ftp://sleep.example.com")) { XCTAssertEqual($0 as? ServerAddress.Problem, .notAnAddress) }
    }

    func testWhatCountsAsHome() {
        for h in ["localhost", "127.0.0.1", "10.1.2.3", "192.168.0.9", "172.16.0.1", "172.31.255.1", "bed.local", "bed.lan", "bed.home.arpa", "::1", "[::1]"] {
            XCTAssertTrue(ServerAddress.isHome(h), h)
        }
        for h in ["172.15.0.1", "172.32.0.1", "8.8.8.8", "sleep.example.com", "192.169.1.1", "local.example.com"] {
            XCTAssertFalse(ServerAddress.isHome(h), h)
        }
    }
}
