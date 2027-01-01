import XCTest
@testable import EmberKit

final class TypedTests: XCTestCase {
    func testDigitsOfAnyScript() {
        XCTAssertEqual(Typed.count("90", most: 4), "90")
        XCTAssertEqual(Typed.count("\u{0669}\u{0660}", most: 4), "90", "Arabic")
        XCTAssertEqual(Typed.count("\u{096F}\u{0966}", most: 4), "90", "Devanagari")
        XCTAssertEqual(Typed.count("12 days", most: 4), "12")
        XCTAssertEqual(Typed.count("123456", most: 4), "1234")
        XCTAssertEqual(Typed.count("½", most: 4), "")
        XCTAssertEqual(Typed.count("", most: 4), "")
    }

    func testDecimals() {
        XCTAssertEqual(Typed.number("4.5"), "4.5")
        XCTAssertEqual(Typed.number("4,5"), "4.5")
        XCTAssertEqual(Typed.number("\u{0664}\u{066B}\u{0665}"), "4.5")
        XCTAssertEqual(Typed.number("about ten"), "about ten")
    }
}
