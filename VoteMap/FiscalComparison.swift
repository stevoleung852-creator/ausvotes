import Charts
import SwiftUI

struct FiscalMetric: Codable, Identifiable {
    let end, metric: String
    let original, latest, share: Double
    let actual: Bool
    var id: String { end + metric }
    var year: String {
        let n = Int(end.prefix(4)) ?? 0
        return "\(n - 1)–\(n % 100)"
    }
    var name: String {
        switch metric {
        case "budget": "Underlying cash balance"
        case "debt": "Net debt"
        case "tax": "Tax receipts"
        default: "Payments"
        }
    }
    static func label(_ v: Double) -> String {
        (v < 0 ? "−" : "") + "$" + abs(v).formatted(.number.precision(.fractionLength(1...3))) + "bn"
    }
}

struct FiscalComparison: View {
    let metrics: [FiscalMetric]
    @State private var selected = "budget"
    private var series: [FiscalMetric] { metrics.filter { $0.metric == selected } }

    var body: some View {
        List {
            Section {
                Picker("Measure", selection: $selected) {
                    ForEach(metrics.filter(\.actual)) { row in Text(row.name).tag(row.metric) }
                }
                Chart(series) { row in
                    BarMark(x: .value("Year", row.year), y: .value("AUD billions", row.original))
                        .position(by: .value("Release", "May Budget"))
                        .foregroundStyle(by: .value("Release", "May Budget"))
                    BarMark(x: .value("Year", row.year), y: .value("AUD billions", row.latest))
                        .position(by: .value("Release", "December update"))
                        .foregroundStyle(by: .value("Release", "December update"))
                }
                .chartForegroundStyleScale(["May Budget": Color.indigo, "December update": Color.teal])
                .frame(height: 200).padding(.vertical, 6)
            } footer: {
                Text("Australian dollars in billions. The 2025–26 outcome is final. Later years show estimates. A negative cash balance indicates a deficit.")
            }
            ForEach(series) { row in
                Section("\(row.year) · \(row.actual ? "Actual outcome" : "Forecast")") {
                    LabeledContent("May Budget", value: FiscalMetric.label(row.original))
                    LabeledContent(row.actual ? "Final outcome" : "Revised forecast", value: FiscalMetric.label(row.latest))
                        .fontWeight(.semibold)
                    LabeledContent("Change", value: (row.latest > row.original ? "+" : "") + FiscalMetric.label(row.latest - row.original))
                    LabeledContent("Share of GDP", value: row.share.formatted() + "%")
                }
                .monospacedDigit()
            }
            Section("Australian Government") {
                Link("Budget 2026–27 · Statement 11", destination: URL(string: "https://budget.gov.au/content/bp1/download/bp1_bs-11.docx")!)
                Link("Final Budget Outcome 2025–26", destination: URL(string: "https://archive.budget.gov.au/2025-26/fbo/download/00_fbo_2025-26.pdf")!)
                Link("Mid-Year Economic and Fiscal Outlook · Appendix E", destination: URL(string: "https://budget.gov.au/content/myefo/index.htm")!)
            }
        }
        .navigationTitle("Federal Budget update")
        .navigationBarTitleDisplayMode(.inline)
    }
}
