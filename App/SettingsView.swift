import SwiftUI

struct SettingsView: View {
    @Environment(ScanController.self) private var scan
    @Environment(\.dismiss) private var dismiss
    @State private var remoteAddress = SharedSettings.shared.remoteAddress
    @State private var scansOnLaunch = SharedSettings.shared.scansOnLaunch
    @State private var notifies = SharedSettings.shared.notifies
    @State private var permissionDenied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://…/deals.json", text: $remoteAddress)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit(useRemoteAddress)
                    if !remoteAddress.isEmpty {
                        if RemoteJSONSource(address: remoteAddress) == nil {
                            Text("Enter a complete link that starts with https://").foregroundStyle(.red)
                        } else {
                            Button("Get deals from this link", action: useRemoteAddress)
                            Button("Scan Frontier from this phone instead") {
                                scan.scanFromPhone()
                                dismiss()
                            }
                        }
                    }
                } header: {
                    Text("Remote deals.json")
                } footer: {
                    Text("With a link here, the app and the widget download that file instead of scanning Frontier. "
                        + "Leave it empty to scan from this phone.")
                }

                Section {
                    Toggle("Scan when the app opens", isOn: $scansOnLaunch)
                } footer: {
                    Text("Skipped when the last scan is less than an hour old.")
                }

                Section {
                    Toggle("Notify me about cheap deals", isOn: $notifies)
                    if permissionDenied {
                        Text("Notifications for GoWild Deals are off in iOS Settings.").foregroundStyle(.red)
                    }
                } footer: {
                    Text("After a scan, for a domestic nonstop under \(DisplayText.price(DealAlert.domesticLimit)) "
                        + "or an international fare under \(DisplayText.price(DealAlert.internationalLimit)).")
                }

                if AppGroup.container == nil {
                    Section("Widget") {
                        Text("The App Group isn't set up, so the widget can't see any deals. The README explains "
                            + "how to set it in Config/Signing.xcconfig.")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .onChange(of: remoteAddress) { _, address in scan.settings.remoteAddress = address }
        .onChange(of: scansOnLaunch) { _, isOn in scan.settings.scansOnLaunch = isOn }
        .onChange(of: notifies) { _, isOn in setNotifies(isOn) }
        .onDisappear { scan.reloadWidgets() }
    }

    private func useRemoteAddress() {
        guard scan.settings.remoteSource != nil else { return }
        scan.refresh()
        dismiss()
    }

    private func setNotifies(_ isOn: Bool) {
        scan.settings.notifies = isOn
        guard isOn else { return }
        Task {
            permissionDenied = !(await DealNotifier.requestPermission())
            if permissionDenied { notifies = false }
        }
    }
}
