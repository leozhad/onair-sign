import XCTest
@testable import OnAirCore

/// "System default" follows the Mac's output; chosen outputs still play, without doubles.
final class AudioOutputTests: XCTestCase {
    let speakers = AudioOutput(id: "BuiltIn", name: "MacBook Pro Speakers", kind: .builtIn, deviceUID: "BuiltIn", dataSource: nil)
    let headset = AudioOutput(id: "USB-1", name: "Desk Headset", kind: .usb, deviceUID: "USB-1", dataSource: nil)
    let kitchen = AudioOutput(id: "AirPlay#2", name: "Kitchen", kind: .airPlay, deviceUID: "AirPlay", dataSource: 2)

    func testSystemDefaultFollowsTheMac() {
        let all = [speakers, headset, kitchen]
        XCTAssertEqual(AudioOutputs.resolve([AudioOutputs.systemDefaultID], all: all, defaults: { _ in [self.headset] }), [headset])
        XCTAssertEqual(AudioOutputs.resolve([AudioOutputs.systemDefaultID], all: all, defaults: { _ in [self.kitchen] }), [kitchen])
    }

    func testChosenOutputsAndDefaultTogether() {
        let all = [speakers, headset, kitchen]
        let both = AudioOutputs.resolve(["BuiltIn", AudioOutputs.systemDefaultID], all: all, defaults: { _ in [self.speakers] })
        XCTAssertEqual(both, [speakers], "the default is the chosen output: plays once")
        XCTAssertEqual(AudioOutputs.resolve(["BuiltIn", "Gone"], all: all, defaults: { _ in [] }), [speakers])
        XCTAssertEqual(AudioOutputs.resolve([AudioOutputs.systemDefaultID], all: all, defaults: { _ in [] }), [])
    }
}
