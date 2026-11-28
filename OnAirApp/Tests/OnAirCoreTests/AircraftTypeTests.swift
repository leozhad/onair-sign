import XCTest
@testable import OnAirCore

final class AircraftTypeTests: XCTestCase {
    func testNames() {
        XCTAssertEqual(AircraftTypes.name("E135"), "EMBRAER 135")
        XCTAssertEqual(AircraftTypes.name("A321"), "A321")
        XCTAssertEqual(AircraftTypes.name("B738"), "737-800")
        XCTAssertEqual(AircraftTypes.name(" b38m "), "737 MAX 8")
        XCTAssertEqual(AircraftTypes.name("ZZZZ"), "ZZZZ", "an unknown type shows its designator")
    }

    /// Every name is a line of the bar on its own: the in-flight screen's line 2 is the full 72 pixels.
    func testNamesFitTheSign() {
        for (code, name) in AircraftTypes.names {
            XCTAssertTrue(code.range(of: #"^[A-Z0-9]{2,4}$"#, options: .regularExpression) != nil, code)
            XCTAssertTrue(name.allSatisfy { $0.isASCII && !$0.isLowercase && PixelFont.glyphs[$0] != nil }, "\(code): \(name)")
            XCTAssertLessThanOrEqual(PixelFont.width(of: name), SignGeometry.width - 2, "\(code): \(name)")
        }
    }
}
