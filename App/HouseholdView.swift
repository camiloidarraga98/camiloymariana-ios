import SwiftUI
import MercadoCore

/// The app and its web link use the same server configured at build time.
@MainActor struct HouseholdLink {
    let origin: URL?
    let client: HouseholdClient

    init(arguments: [String], useLocalCatalog: Bool) {
        let signedOrigin = Bundle.main.object(forInfoDictionaryKey: "CMHouseholdServiceURL") as? String
        var configured = useLocalCatalog ? nil : signedOrigin.flatMap { URL(string: $0) }
        #if DEBUG
        if useLocalCatalog, let index = arguments.firstIndex(of: "--local-household"), arguments.indices.contains(index + 1),
           let url = URL(string: arguments[index + 1]), url.scheme == "http", url.host == "localhost" {
            configured = url
        }
        #endif
        let allowed = configured.flatMap { HouseholdClient.allowed($0) ? $0 : nil }
        origin = allowed
        client = HouseholdClient(origin: allowed)
    }
}

@MainActor struct MarketConnectionView: View {
    let link: HouseholdLink
    let purchases: PurchaseStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if link.origin == nil {
                Text("El mercado compartido no está configurado. Puedes consultar el catálogo.")
            } else if let message = purchases.syncMessage {
                Label(message, systemImage: "wifi.exclamationmark")
                Button("Reintentar") { purchases.reload() }
                    .buttonStyle(MarketActionStyle())
            } else { ProgressView("Conectando al mercado…") }
        }
        .font(.subheadline).padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.porcelain, in: RoundedRectangle(cornerRadius: 14))
    }
}

@MainActor struct HouseholdReports: View {
    let purchases: PurchaseStore
    let catalog: Catalog
    var body: some View {
        List {
            Section {
                ForEach(purchases.inventory.reports.reversed()) { report in
                    VStack(alignment: .leading, spacing: 5) {
                        let source = purchases.ledger.history.first { $0.id == report.purchaseID }
                        Text(source?.lines.first { $0.id == report.productID }?.name ?? report.productID)
                            .font(.headline)
                        Text(report.reportedAt.formatted(date: .abbreviated, time: .shortened))
                        if report.undoneAt != nil {
                            Text("Aviso deshecho").foregroundStyle(Palette.muted)
                        } else if purchases.canUndo(report) {
                            Button("Deshacer") { Task { await purchases.undoEmpty(id: report.id) } }
                                .disabled(!purchases.homeReady || purchases.isSaving || purchases.isReporting)
                        }
                    }
                }
                if purchases.inventory.reports.isEmpty { Text("Aún no has indicado que se acabó un producto.") }
            } header: { Text("Se acabó") }
            Section {
                ForEach(catalog.products) { product in
                    let intervals = ProductIntervals(productID: product.id, history: purchases.ledger.history,
                                                     reports: purchases.inventory.reports)
                    if !intervals.betweenPurchases.isEmpty || !intervals.untilReportedEmpty.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(product.name).font(.headline)
                            LabeledContent("Entre compras", value: average(intervals.betweenPurchases))
                            LabeledContent("Hasta el aviso", value: average(intervals.untilReportedEmpty))
                        }
                    }
                }
            } header: { Text("Promedios por producto") }
            footer: { Text("El tiempo hasta el aviso va desde la compra hasta que alguien pulsa «Se acabó». Los avisos deshechos quedan fuera del promedio.") }
        }
        .navigationTitle("Consumo del hogar")
    }

    private func average(_ intervals: [TimeInterval]) -> String {
        guard !intervals.isEmpty else { return "Sin datos" }
        let days = intervals.reduce(0,+) / Double(intervals.count) / 86400
        if days < 0.1 { return "Menos de 0,1 días" }
        return days.formatted(.number.precision(.fractionLength(0...1))) + (days == 1 ? " día" : " días")
    }
}
