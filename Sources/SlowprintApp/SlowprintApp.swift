import SwiftUI

@main
struct SlowprintApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 720, minHeight: 520)
        }
        .windowResizability(.contentMinSize)
    }
}

private struct ContentView: View {
    var body: some View {
        ContentUnavailableView(
            "slowprint",
            systemImage: "printer.fill",
            description: Text("Virtual printer service is being configured.")
        )
        .padding()
    }
}
