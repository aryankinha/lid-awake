import XCTest
import Foundation
@testable import LidAwakeCore

final class URLCommandTests: XCTestCase {
    private func parse(_ string: String) throws -> LidAwakeURLCommand {
        try XCTUnwrap(LidAwakeURLParser.parse(try XCTUnwrap(URL(string: string))))
    }

    func testArmDefaults() throws {
        XCTAssertEqual(
            try parse("lidawake://on"),
            .arm(ArmURLRequest())
        )
    }

    func testArmMinutes() throws {
        XCTAssertEqual(
            try parse("lidawake://on?minutes=30"),
            .arm(ArmURLRequest(duration: .minutes(30)))
        )
    }

    func testZeroMinutesMeansUnlimited() throws {
        XCTAssertEqual(
            try parse("lidawake://arm?minutes=0"),
            .arm(ArmURLRequest(duration: .unlimited))
        )
    }

    func testMinutesAreCappedAtEightHours() throws {
        XCTAssertEqual(
            try parse("lidawake://on?minutes=99999"),
            .arm(ArmURLRequest(duration: .minutes(480)))
        )
    }

    func testInvalidMinutesAreRejected() throws {
        for value in ["-1", "NaN", "Infinity", "abc", "1e999"] {
            XCTAssertEqual(
                try parse("lidawake://on?minutes=\(value)"),
                .invalid("Enter a valid number of minutes for this session."),
                "minutes=\(value)"
            )
        }
    }

    func testModeAndTripOverrides() throws {
        XCTAssertEqual(
            try parse("lidawake://on?mode=system&trip=0"),
            .arm(ArmURLRequest(mode: .system, tripMode: false))
        )
    }

    func testInvalidModeIsRejected() throws {
        XCTAssertEqual(
            try parse("lidawake://on?mode=sleep"),
            .invalid("Use clamshell or system for the session mode.")
        )
    }

    func testInvalidTripIsRejected() throws {
        XCTAssertEqual(
            try parse("lidawake://on?trip=yes"),
            .invalid("Use 0 or 1 for Trip Mode.")
        )
    }

    func testCommandAliases() throws {
        XCTAssertEqual(try parse("lidawake://disarm"), .off)
        XCTAssertEqual(try parse("lidawake://exit"), .quit)
        XCTAssertEqual(try parse("lidawake://diagnostics"), .status)
        XCTAssertEqual(try parse("lidawake://toggle"), .toggle)
    }

    func testUnknownHostAndSchemeAreIgnored() throws {
        XCTAssertEqual(try parse("lidawake://unknown"), .unknown)
        XCTAssertEqual(try parse("https://example.com/on"), .unknown)
    }

    func testHostIsCaseInsensitive() throws {
        XCTAssertEqual(try parse("lidawake://ON?minutes=5"), .arm(ArmURLRequest(duration: .minutes(5))))
    }

    func testRenderFlags() throws {
        XCTAssertEqual(
            try parse("lidawake://render?advanced=1&light=1"),
            .render(showAdvanced: true, light: true)
        )
        XCTAssertEqual(
            try parse("lidawake://render"),
            .render(showAdvanced: false, light: false)
        )
    }

    func testPercentEncodedValuesAreDecoded() throws {
        XCTAssertEqual(
            try parse("lidawake://on?minutes=%33%30"),
            .arm(ArmURLRequest(duration: .minutes(30)))
        )
    }

    func testDuplicateKeysUseTheLastValue() throws {
        XCTAssertEqual(
            try parse("lidawake://on?minutes=1&minutes=2"),
            .arm(ArmURLRequest(duration: .minutes(2)))
        )
    }

    func testMissingHostIsIgnored() throws {
        XCTAssertEqual(try parse("lidawake:///on"), .unknown)
    }
}
