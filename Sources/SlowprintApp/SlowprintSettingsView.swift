import SlowprintCore
import SwiftUI

struct SlowprintSettingsView: View {
    @Bindable var model: SlowprintAppModel

    var body: some View {
        Form {
            Section {
                Picker("Real printer", selection: destinationBinding) {
                    if model.printers.isEmpty {
                        Text("No printers configured").tag(nil as PrinterID?)
                    }
                    ForEach(model.printers) { printer in
                        Text(printer.displayName).tag(printer.id as PrinterID?)
                    }
                }
                .disabled(model.isRefreshing)

                HStack {
                    Button("Refresh") {
                        Task { await model.refreshPrinters() }
                    }
                    .disabled(model.isRefreshing)
                    if model.isRefreshing {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            } header: {
                Text("Destination")
            } footer: {
                Text("slowprint instances are excluded automatically.")
            }

            Section("Sheet handling") {
                Picker("Two-sided", selection: duplexBinding) {
                    ForEach(DuplexMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                LabeledContent("Pause") {
                    HStack {
                        TextField(
                            "Seconds",
                            value: delayBinding,
                            format: .number.precision(.fractionLength(0 ... 1))
                        )
                        .frame(width: 90)
                        .multilineTextAlignment(.trailing)
                        Text("seconds")
                            .foregroundStyle(.secondary)
                    }
                }

                Picker("Apply pause", selection: pauseBasisBinding) {
                    ForEach(PauseBasis.allCases) { basis in
                        Text(basis.label).tag(basis)
                    }
                }

                if model.configuration.duplex.isDuplex,
                   model.configuration.pauseBasis == .impression
                {
                    Label(
                        "Automatic duplexers cannot stop between sides. slowprint waits twice the selected time after each two-sided sheet.",
                        systemImage: "info.circle"
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }

            if !mirroredSettings.isEmpty {
                Section("Printer settings") {
                    ForEach(mirroredSettings) { setting in
                        Picker(setting.label, selection: valueBinding(for: setting)) {
                            Text("Printer default").tag(nil as String?)
                            ForEach(setting.choices) { choice in
                                Text(choice.label).tag(choice.value as String?)
                            }
                        }
                    }
                }
            }

            Section {
                Toggle("Launch slowprint at login", isOn: launchAtLoginBinding)
            } footer: {
                Text(
                    "Add “slowprint” once in System Settings → Printers & Scanners. Keep this app running while printing to it."
                )
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Print pacing")
    }

    private var mirroredSettings: [PrinterSettingDescriptor] {
        model.settings.filter { $0.category != .duplex }
    }

    private var destinationBinding: Binding<PrinterID?> {
        Binding(
            get: { model.configuration.destinationID },
            set: { id in Task { await model.selectDestination(id) } }
        )
    }

    private var delayBinding: Binding<Double> {
        Binding(
            get: { model.configuration.delay.seconds },
            set: { value in Task { await model.setDelay(seconds: value) } }
        )
    }

    private var duplexBinding: Binding<DuplexMode> {
        Binding(
            get: { model.configuration.duplex },
            set: { value in Task { await model.setDuplex(value) } }
        )
    }

    private var pauseBasisBinding: Binding<PauseBasis> {
        Binding(
            get: { model.configuration.pauseBasis },
            set: { value in Task { await model.setPauseBasis(value) } }
        )
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { model.launchAtLogin },
            set: { value in Task { await model.setLaunchAtLogin(value) } }
        )
    }

    private func valueBinding(
        for setting: PrinterSettingDescriptor
    ) -> Binding<String?> {
        Binding(
            get: { model.configuration.selectedValues[setting.id] },
            set: { value in Task { await model.setValue(value, for: setting) } }
        )
    }
}
