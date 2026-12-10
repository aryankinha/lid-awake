import AppKit

/// The app is an accessory (`LSUIElement`) application with no visible menu
/// bar, but AppKit still uses the main menu for standard key equivalents. A
/// missing main menu is why Cmd-Q previously did nothing.
@MainActor
enum ApplicationMenu {
    static func make() -> NSMenu {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu(title: "LidAwake")
        let quit = NSMenuItem(
            title: "Quit LidAwake",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quit.target = NSApplication.shared
        appMenu.addItem(quit)
        appMenuItem.submenu = appMenu
        return mainMenu
    }

    static func install() {
        NSApplication.shared.mainMenu = make()
    }
}
