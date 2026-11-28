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

    /// Home Assistant's live flight package writes the name into flight.json from its own copy.
    func testHomeAssistantHasTheSameTable() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("BarApp/home-assistant-flight.yaml")
        let yaml = try String(contentsOf: url, encoding: .utf8)
        let start = try XCTUnwrap(yaml.range(of: "# aircraft types: start")), end = try XCTUnwrap(yaml.range(of: "# aircraft types: end"))
        var table: [String: String] = [:]
        for line in yaml[start.upperBound..<end.lowerBound].split(separator: "\n") {
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0] != "types" else { continue }
            table[String(parts[0])] = parts[1].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        XCTAssertEqual(table, AircraftTypes.names)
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
