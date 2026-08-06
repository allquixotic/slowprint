import AppKit
import SwiftUI

@MainActor
private final class SlowprintApplicationDelegate: NSObject, NSApplicationDelegate {
    var prepareForTermination: (@MainActor @Sendable () async -> Void)?
    private var isPreparingForTermination = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The shared Info.plist declares LSUIElement so the bundled background
        // agent can never claim a Dock tile when AppKit checks it in to
        // Launch Services. The GUI alone opts back in to regular activation,
        // so Dock and menu-bar presence last exactly as long as this process.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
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

    func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication
    ) -> Bool {
        true
    }

    func applicationShouldTerminate(
        _ sender: NSApplication
    ) -> NSApplication.TerminateReply {
        guard let prepareForTermination else {
            return .terminateNow
        }
        guard !isPreparingForTermination else {
            return .terminateLater
        }

        isPreparingForTermination = true
        Task { @MainActor in
            await prepareForTermination()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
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
                    applicationDelegate.prepareForTermination = {
                        await model.prepareForTermination()
                    }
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
