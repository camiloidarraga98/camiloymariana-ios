import SwiftUI
import Security
import MercadoCore

/// The origin is a build setting, never text entered alongside a credential.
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
        client = HouseholdClient(origin: allowed, token: allowed.flatMap { Self.load($0) })
    }

    private static func query(_ origin: URL) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "co.camiloymariana.mercado.private.hogar",
         kSecAttrAccount as String: origin.absoluteString]
    }
    private static func load(_ origin: URL) -> String? {
        var lookup = query(origin)
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    func pair(_ grant: String) async throws {
        guard let origin else { throw CatalogError.invalidResponse }
        try await client.pair(with: grant) {
            try await Self.save(grant, origin: origin)
        }
    }
    private static func save(_ grant: String, origin: URL) throws {
        let lookup = Self.query(origin)
        let value: [String: Any] = [
            kSecValueData as String: Data(grant.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemAdd(lookup.merging(value) { _, new in new } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(lookup as CFDictionary, value as CFDictionary)
        }
        guard status == errSecSuccess else { throw CatalogError.invalidResponse }
    }
}

@MainActor struct HomeAccessView: View {
    let link: HouseholdLink
    let purchases: PurchaseStore
    @State private var credential = ""
    @State private var error: String?
    @State private var pairing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Hogar compartido", systemImage: "lock.fill").font(.headline)
            if link.origin == nil {
                Text("El servicio privado aún no está configurado. Puedes consultar el catálogo.")
            } else if purchases.needsPairing {
                Text("Usa el mismo código en la web y en tus otros dispositivos. Solo tendrás que introducirlo una vez en este iPhone.")
                SecureField("Código del hogar", text: $credential)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .textFieldStyle(.roundedBorder)
                Button("Vincular este iPhone") {
                    pairing = true
                    Task {
                        defer { pairing = false; credential = "" }
                        do {
                            try await link.pair(credential.trimmingCharacters(in: .whitespacesAndNewlines))
                            await purchases.refresh()
                        } catch { self.error = "No se pudo vincular. Revisa el código del hogar y la conexión." }
                    }
                }
                .buttonStyle(MarketActionStyle()).disabled(credential.isEmpty || pairing)
                if let error { Text(error).foregroundStyle(Palette.terracotta) }
            } else if let message = purchases.syncMessage {
                Text(message)
                Button("Reintentar") { purchases.reload() }
            } else { ProgressView("Consultando el hogar…") }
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
