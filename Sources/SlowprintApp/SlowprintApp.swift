import SwiftUI

@main
struct SlowprintApp: App {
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
