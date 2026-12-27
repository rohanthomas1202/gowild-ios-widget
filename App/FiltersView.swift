import SwiftUI

struct FiltersView: View {
    @Environment(ScanController.self) private var scan
    @Environment(\.dismiss) private var dismiss

    /// The slider's right end stands for any price.
    private static let anyPrice = 410.0

    var body: some View {
        @Bindable var scan = scan
        NavigationStack {
            Form {
                Section("From") {
                    Picker("From", selection: $scan.filter.origin) {
                        Text("Both").tag(DealFilter.Origin.both)
                        Text("DFW").tag(DealFilter.Origin.DFW)
                        Text("AUS").tag(DealFilter.Origin.AUS)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                Section {
                    Toggle("Nonstop only", isOn: $scan.filter.nonstopOnly)
                    VStack(alignment: .leading) {
                        LabeledContent("Max price", value: maxPriceText)
                        Slider(value: maxPrice, in: 20...Self.anyPrice, step: 10) { Text("Max price") }
                            .accessibilityValue(maxPriceText)
                    }
                } footer: {
                    Text("The widget uses these filters too.")
                }
                Button("Reset") { scan.filter = DealFilter() }.disabled(!scan.filter.isActive)
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .onDisappear { scan.reloadWidgets() }
    }

    private var maxPrice: Binding<Double> {
        Binding {
            scan.filter.maxPrice ?? Self.anyPrice
        } set: { price in
            scan.filter.maxPrice = price < Self.anyPrice ? price : nil
        }
    }

    private var maxPriceText: String { scan.filter.maxPrice.map(DisplayText.price) ?? "Any" }
}
