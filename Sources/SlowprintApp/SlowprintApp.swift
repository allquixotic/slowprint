import AppKit
import SwiftUI

@MainActor
private final class SlowprintApplicationDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard
            let iconURL = Bundle.main.url(
                forResource: "slowprint",
                withExtension: "icns"
            ),
            let icon = NSImage(contentsOf: iconURL)
        else {
            return
        }
        NSApplication.shared.applicationIconImage = icon
    }
}

@main
struct SlowprintApp: App {
    @NSApplicationDelegateAdaptor(SlowprintApplicationDelegate.self)
    private var applicationDelegate
    @State private var model = SlowprintAppModel()

    var body: some Scene {
        WindowGroup {
            SlowprintContentView(model: model)
                .frame(minWidth: 780, minHeight: 620)
                .task {
                    await model.start()
                }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Refresh Printers") {
                    Task { await model.refreshPrinters() }
                }
                .keyboardShortcut("r")
            }
        }

        Settings {
            SlowprintSettingsView(model: model)
                .frame(width: 520)
                .padding()
        }
    }
}
