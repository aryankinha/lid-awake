import XCTest
import AppKit
@testable import LidAwakeApp

@MainActor
final class ApplicationMenuTests: XCTestCase {
    func testMainMenuHasCmdQQuit() throws {
        let menu = ApplicationMenu.make()
        let appMenuItem = try XCTUnwrap(menu.items.first)
        let appMenu = try XCTUnwrap(appMenuItem.submenu)
        let quit = try XCTUnwrap(appMenu.items.first)

        XCTAssertEqual(quit.title, "Quit LidAwake")
        XCTAssertEqual(quit.keyEquivalent, "q")
        XCTAssertEqual(quit.keyEquivalentModifierMask, .command)
        XCTAssertEqual(quit.action, #selector(NSApplication.terminate(_:)))
        XCTAssertTrue(quit.target === NSApplication.shared)
    }
}
