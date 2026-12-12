import SwiftUI
import MercadoCore

@MainActor struct PurchasesView: View {
    @Bindable var purchases: PurchaseStore
    @Bindable var market: MercadoStore
    let reminders: CarullaReminders
    @State private var sheet: ActionSheet?
    @State private var dismissDraft = false
    private enum ActionSheet: String, Identifiable {
        case start, selectProduct, receipt
        var id: String { rawValue }
    }

    var body: some View {
        List {
            Section {
                BrandHeader(title: "Mis", subtitle: "compras")
                    .listRowInsets(EdgeInsets())
                HStack {
                    Label("Solo en este iPhone", systemImage: "lock.fill")
                    Spacer()
                    Text(purchases.ledger.history.count == 1 ? "1 registro" : "\(purchases.ledger.history.count) registros")
                }
                .font(.caption).foregroundStyle(Palette.muted)
            }
            .listRowBackground(Palette.ivory).listRowSeparator(.hidden)

            if !purchases.storageAvailable {
                Section {
                    Label("No pudimos abrir tus compras", systemImage: "exclamationmark.circle")
                    Button("Reintentar") { purchases.reload() }
                }.listRowBackground(Color.white.opacity(0.75))
            } else if let draft = purchases.ledger.draft {
                draftSections(draft)
            } else {
                Section {
                    Button { sheet = .start } label: {
                        Label("Nueva compra", systemImage: "cart.badge.plus")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("purchase-new")
                }.listRowBackground(Palette.ivory)
            }

            if purchases.storageAvailable && !purchases.ledger.history.isEmpty {
                Section("Resumen") {
                    NavigationLink {
                        PurchaseStatisticsView(history: purchases.ledger.history)
                    } label: {
                        Label("Estadísticas de compras", systemImage: "chart.bar")
                    }
                    .accessibilityIdentifier("purchase-stats")
                }.listRowBackground(Color.white.opacity(0.75))

                Section("Historial") {
                    ForEach(purchases.ledger.history) { purchase in
                        NavigationLink { PurchaseDetail(purchase: purchase) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "basket")
                                    .foregroundStyle(Palette.olive)
                                    .frame(width: 40, height: 40)
                                    .background(Palette.olive.opacity(0.10), in: Circle())
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(purchase.store).font(.headline)
                                    Text(purchase.finishedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption).foregroundStyle(Palette.muted)
                                    if let receipt = purchase.receipt {
                                        Text(receipt.amount.formatted(.currency(code: receipt.currency.rawValue)))
                                            .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.olive)
                                    }
                                }
                            }.padding(.vertical, 3)
                        }
                        .accessibilityIdentifier("purchase-history-row")
                    }
                }.listRowBackground(Color.white.opacity(0.75))
            } else if purchases.storageAvailable && purchases.ledger.draft == nil {
                Section {
                    ContentUnavailableView("Aún no hay compras", systemImage: "cart", description: Text("Las compras que finalices aparecerán aquí."))
                        .listRowBackground(Palette.ivory)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden).background(Palette.ivory)
        .foregroundStyle(Palette.night)
        .navigationTitle("Compras").navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.ivory, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) { MarketWordmark() }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    CarullaRemindersView(reminders: reminders)
                } label: { Image(systemName: "bell") }
                .accessibilityLabel("Avisos de Carulla")
                .accessibilityIdentifier("carulla-reminders")
            }
        }
        .sheet(item: $sheet) { action in
            switch action {
            case .start:
                NewPurchaseSheet(purchases: purchases, entries: market.entries)
            case .selectProduct:
                PurchaseProductSheet(purchases: purchases, market: market)
            case .receipt:
                ReceiptSheet(purchases: purchases)
            }
        }
        .alert("No se pudo guardar", isPresented: Binding(
            get: { sheet == nil && purchases.error != nil },
            set: { if !$0 && sheet == nil { purchases.error = nil } }
        )) {
            Button("Entendido") { purchases.error = nil }
        } message: { Text(purchases.error ?? "") }
        .confirmationDialog("¿Descartar esta compra?", isPresented: $dismissDraft, titleVisibility: .visible) {
            Button("Descartar compra", role: .destructive) { purchases.discard() }
            Button("Volver", role: .cancel) {}
        } message: { Text("No aparecerá en tu historial y «Mi lista» no cambiará.") }
    }

    @ViewBuilder private func draftSections(_ draft: PurchaseDraft) -> some View {
        let checked = draft.lines.filter(\.checked).count
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(draft.store).font(.system(.title2, design: .serif))
                Text("\(checked) de \(draft.lines.count) productos marcados").font(.subheadline).foregroundStyle(Palette.muted)
            }.padding(.vertical, 5)
            Button { sheet = .selectProduct } label: { Label("Añadir desde catálogo", systemImage: "plus.circle") }
                .accessibilityIdentifier("purchase-find")
        } header: {
            Text("Compra en curso").foregroundStyle(Palette.olive)
        }.listRowBackground(Color.white.opacity(0.75))
        if !draft.lines.isEmpty {
            Section("Marca lo que llevas") {
                ForEach(draft.lines) { line in
                    VStack(alignment: .leading) {
                        Button { purchases.toggleChecked(id: line.id) } label: {
                            Label(line.name, systemImage: line.checked ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(line.checked ? Palette.olive : Palette.night)
                                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("purchase-check-\(line.id)")
                        .accessibilityValue(line.checked ? "Marcado" : "Sin marcar")
                        Stepper("Cantidad: \(line.quantity)", value: Binding {
                            purchases.ledger.draft?.lines.first(where: { $0.id == line.id })?.quantity ?? line.quantity
                        } set: { purchases.setQuantity(id: line.id, quantity: $0) }, in: 1...99)
                            .font(.subheadline).foregroundStyle(Palette.muted)
                    }.swipeActions {
                        Button("Retirar", role: .destructive) { purchases.remove(id: line.id) }
                    }
                }
            }.listRowBackground(Color.white.opacity(0.75))
        }
        Section {
            Button { sheet = .receipt } label: {
                Label("Finalizar compra", systemImage: "checkmark.seal")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(checked == 0)
            .accessibilityIdentifier("purchase-finish")

            Button("Descartar compra", role: .destructive) { dismissDraft = true }
                .foregroundStyle(Palette.terracotta)
        } footer: {
            Text("Solo se guardan los productos marcados. Esta compra no cambia «Mi lista».")
        }.listRowBackground(Palette.ivory)
    }
}

@MainActor private func errorBinding(_ store: PurchaseStore) -> Binding<Bool> {
    Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })
}

@MainActor private struct NewPurchaseSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var purchases: PurchaseStore
    let entries: [ShoppingEntry]
    @State private var store = PurchaseStore.suggestedStores.first ?? ""
    @State private var custom = ""
    @State private var includePending = true
    private let other = ""
    private var name: String { store == other ? custom.trimmingCharacters(in: .whitespacesAndNewlines) : store }
    var body: some View {
        NavigationStack {
            Form {
                Section("¿Dónde vas a comprar?") {
                    Picker("Tienda", selection: $store) {
                        ForEach(PurchaseStore.suggestedStores, id: \.self) { Text($0).tag($0) }
                        Text("Otra tienda").tag(other)
                    }.pickerStyle(.inline)
                    if store == other {
                        TextField("Nombre de la tienda", text: $custom)
                            .textInputAutocapitalization(.words)
                            .accessibilityIdentifier("purchase-custom-store")
                    }
                }
                if entries.contains(where: { !$0.isBought }) {
                    Section {
                        Toggle("Incluir pendientes de «Mi lista»", isOn: $includePending).tint(Palette.olive)
                    } footer: { Text("Se copian a esta compra. Tu lista original queda igual.") }
                }
            }
            .scrollContentBackground(.hidden).background(Palette.ivory)
            .navigationTitle("Nueva compra").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Iniciar") {
                        if purchases.start(store: name, entries: includePending ? entries : []) { dismiss() }
                    }
                    .disabled(!(1...60).contains(name.count))
                    .accessibilityIdentifier("purchase-start")
                }
            }
            .alert("No se pudo iniciar", isPresented: errorBinding(purchases)) {
                Button("Entendido") { purchases.error = nil }
            } message: { Text(purchases.error ?? "") }
        }.tint(Palette.night)
    }
}

@MainActor private struct PurchaseProductSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var purchases: PurchaseStore
    @Bindable var market: MercadoStore
    @State private var query = ""
    var body: some View {
        NavigationStack {
            List {
                ForEach(market.catalog.filtered(query: query).categories) { category in
                    Section(category.label) {
                        ForEach(category.items) { product in
                            let added = purchases.ledger.draft?.lines.contains(where: { $0.id == product.id }) == true
                            Button {
                                purchases.add(product, category: category.label)
                            } label: {
                                Label(product.name, systemImage: added ? "checkmark" : "plus.circle")
                                    .foregroundStyle(added ? Palette.muted : Palette.olive)
                            }.disabled(added)
                        }
                    }.listRowBackground(Color.white.opacity(0.75))
                }
                if market.catalog.filtered(query: query).products.isEmpty {
                    if market.isLoading {
                        ProgressView("Cargando catálogo…")
                    } else if !market.hasLoaded {
                        Button("Volver a cargar el catálogo") { Task { await market.refresh() } }
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Palette.ivory)
            .navigationTitle("Añadir a la compra").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Buscar productos")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
            .alert("No se pudo añadir", isPresented: errorBinding(purchases)) {
                Button("Entendido") { purchases.error = nil }
            } message: { Text(purchases.error ?? "") }
        }.tint(Palette.night)
    }
}

@MainActor private struct ReceiptSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var purchases: PurchaseStore
    @State private var amount = ""
    @State private var currency: PurchaseCurrency = .cop
    private var receipt: PurchaseReceipt? { PurchaseReceipt(amount, currency: currency) }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Total", text: $amount).keyboardType(.decimalPad)
                    Picker("Moneda", selection: $currency) {
                        ForEach(PurchaseCurrency.allCases) { Text($0.rawValue).tag($0) }
                    }
                } header: { Text("Recibo (opcional)") } footer: {
                    Text("Escribe el total sin separadores de miles. Puedes guardar sin indicar un monto.")
                }
            }
            .scrollContentBackground(.hidden).background(Palette.ivory)
            .navigationTitle("Finalizar compra").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Volver") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        if purchases.finish(receipt: receipt) { dismiss() }
                    }
                    .disabled(!amount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && receipt == nil)
                    .accessibilityIdentifier("purchase-save")
                }
            }
            .alert("No se pudo guardar", isPresented: errorBinding(purchases)) {
                Button("Entendido") { purchases.error = nil }
            } message: { Text(purchases.error ?? "") }
        }.tint(Palette.night)
    }
}

private struct PurchaseDetail: View {
    let purchase: CompletedPurchase
    var body: some View {
        List {
            Section {
                LabeledContent("Tienda", value: purchase.store)
                LabeledContent("Fecha", value: purchase.finishedAt.formatted(date: .abbreviated, time: .shortened))
                if let receipt = purchase.receipt {
                    LabeledContent("Total", value: receipt.amount.formatted(.currency(code: receipt.currency.rawValue)))
                }
            }.listRowBackground(Color.white.opacity(0.75))
            Section("Productos comprados") {
                ForEach(purchase.lines) { line in
                    LabeledContent(line.name, value: "\(line.quantity)")
                }
            }.listRowBackground(Color.white.opacity(0.75))
        }
        .scrollContentBackground(.hidden).background(Palette.ivory)
        .navigationTitle("Detalle de compra").navigationBarTitleDisplayMode(.inline)
    }
}

private struct PurchaseStatisticsView: View {
    let history: [CompletedPurchase]
    @State private var selectedStore: String?
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var textSize
    var body: some View {
        let all = PurchaseStatistics(history: history)
        let stats = PurchaseStatistics(history: history, store: selectedStore)
        List {
            Section {
                Picker("Tienda", selection: $selectedStore) {
                    Text("Todas").tag(nil as String?)
                    ForEach(all.stores) { Text($0.label).tag(Optional($0.label)) }
                }
                let average = stats.averageUnits.formatted(.number.precision(.fractionLength(0...1)))
                if widthClass == .regular && !textSize.isAccessibilitySize {
                    HStack(spacing: 12) {
                        summaryMetric("Compras", value: "\(stats.visits)", tint: Palette.olive)
                        summaryMetric("Unidades por compra", value: average, tint: Palette.terracotta)
                    }
                    .padding(.vertical, 4)
                } else {
                    LabeledContent("Compras", value: "\(stats.visits)")
                    LabeledContent("Unidades por compra", value: average)
                }
            }.listRowBackground(Color.white.opacity(0.75))
            if selectedStore == nil {
                Section("Tiendas más visitadas") {
                    ForEach(stats.stores) { frequencyRow($0, maximum: stats.stores.first?.visits ?? 1) }
                }.listRowBackground(Color.white.opacity(0.75))
            }
            Section("Productos más repetidos") {
                ForEach(stats.products.prefix(10)) { frequencyRow($0, maximum: stats.products.first?.visits ?? 1) }
            }.listRowBackground(Color.white.opacity(0.75))
            Section {
                if stats.spending.isEmpty {
                    Text("Aún no hay recibos con monto.").foregroundStyle(Palette.muted)
                }
                ForEach(stats.spending) { spending in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(spending.currency.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.terracotta)
                        LabeledContent("Gasto registrado", value: spending.total.formatted(.currency(code: spending.currency.rawValue)))
                        LabeledContent("Promedio por recibo", value: spending.average.formatted(.currency(code: spending.currency.rawValue)))
                        Text("Recibos con monto: \(spending.recordedReceipts)").font(.caption).foregroundStyle(Palette.muted)
                    }.padding(.vertical, 4)
                }
            } header: { Text("Gasto por moneda") }
              footer: { Text("Los promedios excluyen las compras sin monto.") }
              .listRowBackground(Color.white.opacity(0.75))
        }
        .scrollContentBackground(.hidden).background(Palette.ivory)
        .navigationTitle("Estadísticas").navigationBarTitleDisplayMode(.inline)
    }
    private func summaryMetric(_ label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.system(.title2, design: .serif).weight(.semibold)).monospacedDigit()
            Text(label).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(tint)
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value)")
    }

    private func frequencyRow(_ value: PurchaseStatistics.Frequency, maximum: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(value.label).foregroundStyle(Palette.night)
                Spacer()
                Text(value.visits == 1 ? "1 compra" : "\(value.visits) compras").foregroundStyle(Palette.muted)
            }
            ProgressView(value: Double(value.visits), total: Double(maximum))
                .tint(Palette.olive).accessibilityHidden(true)
            Text(value.units == 1 ? "1 unidad" : "\(value.units) unidades")
                .font(.caption).foregroundStyle(Palette.muted)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("purchase-frequency-\(value.id)")
    }
}
