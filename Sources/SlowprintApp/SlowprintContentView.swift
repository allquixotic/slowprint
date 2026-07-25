import SlowprintCore
import SwiftUI

struct SlowprintContentView: View {
    @Bindable var model: SlowprintAppModel

    var body: some View {
        NavigationSplitView {
            List {
                Section("Virtual printer") {
                    Label(model.serviceState.label, systemImage: serviceIcon)
                        .foregroundStyle(serviceColor)
                    if model.canStopService {
                        Button("Stop slowprint") {
                            Task { await model.stopService() }
                        }
                        .disabled(model.serviceState == .stopping)
                    } else {
                        Button("Start slowprint") {
                            Task { await model.startService() }
                        }
                    }
                }

                Section("Print jobs") {
                    if model.jobs.isEmpty {
                        Text("No jobs yet")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.jobs) { job in
                            JobRow(job: job) {
                                Task { await model.cancel(job: job) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("slowprint")
            .navigationSplitViewColumnWidth(min: 260, ideal: 300)
        } detail: {
            SlowprintSettingsView(model: model)
                .padding(28)
        }
        .alert(
            "slowprint needs attention",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.dismissError() } }
            )
        ) {
            Button("OK") { model.dismissError() }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var serviceIcon: String {
        switch model.serviceState {
        case .running: "printer.fill"
        case .starting: "hourglass"
        case .stopping: "hourglass"
        case .stopped: "printer"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    private var serviceColor: Color {
        switch model.serviceState {
        case .running: .green
        case .starting: .orange
        case .stopping: .orange
        case .stopped: .secondary
        case .failed: .red
        }
    }
}

private struct JobRow: View {
    let job: SourceJobSnapshot
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(job.title)
                .lineLimit(1)
            Text(stateLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
            if canCancel {
                Button("Cancel", role: .destructive, action: cancel)
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
        .padding(.vertical, 3)
    }

    private var canCancel: Bool {
        switch job.state {
        case .completed, .cancelled, .failed: false
        default: true
        }
    }

    private var stateLabel: String {
        switch job.state {
        case .queued: "Queued"
        case .validating: "Checking PDF and printer"
        case let .slicing(completed, total): "Preparing sheet \(completed + 1) of \(total)"
        case let .submitting(sheet, total): "Sending sheet \(sheet) of \(total)"
        case let .waitingForPrinter(sheet, total): "Printing sheet \(sheet) of \(total)"
        case let .cooling(sheet, total, milliseconds):
            "Cooling after sheet \(sheet) of \(total) — \(milliseconds / 1_000)s"
        case .completed: "Completed"
        case .cancelled: "Cancelled"
        case let .failed(message): "Failed: \(message)"
        }
    }
}
