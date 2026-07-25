import AppKit
import SwiftUI

@MainActor
private final class SlowprintApplicationDelegate: NSObject, NSApplicationDelegate {
    var prepareForTermination: (@MainActor @Sendable () async -> Void)?
    private var isPreparingForTermination = false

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
