import XCTest
@testable import OnAirCore

/// Flights from calendar entries. Every title here is made up.
final class FlightTests: XCTestCase {
    private func flight(_ title: String, location: String = "", notes: String = "") -> Flight? {
        FlightDetector.detect(title: title, location: location, notes: notes)
    }

    func testTravelAppStyles() {
        // A plane emoji, invisible spaces round an arrow, a bullet and a flight number.
        XCTAssertEqual(flight("\u{2708}\u{FE0F} SEA\u{200B}\u{2192}\u{200B}SFO \u{2022} AS 330"),
                       Flight(route: "SEA-SFO", number: "AS 330"))
        XCTAssertEqual(flight("\u{1F6EB} Flight to Denver"), Flight(route: nil, number: nil))
        XCTAssertEqual(flight("SEA -> SFO"), Flight(route: "SEA-SFO"))
        XCTAssertEqual(flight("SEA \u{2708} SFO"), Flight(route: "SEA-SFO"))
        XCTAssertEqual(flight("SEA-SFO"), Flight(route: "SEA-SFO"))
        XCTAssertEqual(flight("SEA to SFO"), Flight(route: "SEA-SFO"))
        XCTAssertEqual(flight("SEA\u{2013}SFO \u{2022} Seat 14C"), Flight(route: "SEA-SFO"))
        XCTAssertEqual(flight("UA123"), Flight(number: "UA 123"))
        XCTAssertEqual(flight("Flight: B6 456"), Flight(number: "B6 456"))
        XCTAssertEqual(flight("Flight to Las Vegas (WN 1234)"), Flight(number: "WN 1234"))
        XCTAssertEqual(flight("Example Airlines DL 88 BOS to ORD"), Flight(route: "BOS-ORD", number: "DL 88"))
        XCTAssertEqual(flight("TripIt: PDX to SJC"), Flight(route: "PDX-SJC"))
        XCTAssertEqual(flight("Departs SEA-SFO"), Flight(route: "SEA-SFO"))
        XCTAssertEqual(flight("AS 330", location: "Example International Airport, Terminal 2"), Flight(number: "AS 330"))
        XCTAssertEqual(flight("Weekend trip", location: "\u{2708} Example Air"), Flight())
    }

    func testOrdinaryMeetingsAreNotFlights() {
        for title in ["Q4 OKR sync", "AWS-SFO offsite planning", "QBR - SFO team", "DL 2026 review", "Q4 2026 planning",
                      "Flight review", "Flight Club social", "Ops review: ATL-ORD routes", "1:1 with Sam",
                      "API to SDK migration", "Budget Review", "Depart early", "Roadmap (12A)", "AAA-AAA"] {
            XCTAssertNil(flight(title), title)
        }
        XCTAssertNil(flight("Team sync", notes: "Book your flight before the offsite"), "notes alone never make a flight")
        XCTAssertNil(flight("Team sync", location: "Conference room by the airport"))
    }

    func testTheCalendarSourcesFillItIn() {
        let mcp = CalendarRules.meetings(from: [[
            "subject": "SEA \u{2192} SFO", "start": "2027-01-15T09:40:00Z", "end": "2027-01-15T11:50:00Z",
            "status": "Busy", "response": "Organizer", "location": "",
        ]], accept: ["Organizer"])
        XCTAssertEqual(mcp.first?.flight?.route, "SEA-SFO")
        XCTAssertEqual(mcp.first?.announces, false, "no spoken warning for a flight")
        let ek = EventKitRules.meeting(from: CalendarEventInfo(
            id: "x", title: "AS 330", start: Date(timeIntervalSince1970: 1_800_000_000),
            end: Date(timeIntervalSince1970: 1_800_007_200), notes: "Imported from https://www.tripit.com/trip/show"))
        XCTAssertEqual(ek?.flight?.number, "AS 330")
        let meeting = EventKitRules.meeting(from: CalendarEventInfo(
            id: "y", title: "Q4 OKR sync", start: Date(timeIntervalSince1970: 1_800_000_000),
            end: Date(timeIntervalSince1970: 1_800_003_600), location: "https://example.zoom.us/j/1"))
        XCTAssertNil(meeting?.flight)
        XCTAssertEqual(meeting?.announces, true)
    }

    func testOldSavedMeetingsStillDecode() throws {
        let json = #"{"id":"a","start":0,"end":60,"platform":"zoom","title":"Q4"}"#
        let m = try JSONDecoder().decode(Meeting.self, from: Data(json.utf8))
        XCTAssertNil(m.flight)
    }
}
