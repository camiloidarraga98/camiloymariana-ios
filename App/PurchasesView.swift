import SwiftUI
import MercadoCore

@MainActor struct PurchasesView: View {
    @Bindable var purchases: PurchaseStore
    @Bindable var market: MercadoStore
    let reminders: CarullaReminders
    let isDemo: Bool
    let householdOrigin: URL?
    @State private var sheet: ActionSheet?
    @State private var dismissDraft = false
    @State private var cartQuery = ""
    @State private var markedOnly = false
    private enum ActionSheet: String, Identifiable {
        case start, selectProduct, scan, receipt
        var id: String { rawValue }
    }

    var body: some View {
        List {
            Section {
                BrandHeader(title: "Mis", subtitle: "compras")
                    .listRowInsets(EdgeInsets())
                HStack {
                    if purchases.usesServer && !purchases.homeReady {
                        Label(purchases.syncMessage == nil ? "Conectando…" : "Sin conexión", systemImage: "network")
                    } else if purchases.usesServer {
                        Label(purchases.isSaving ? "Guardando…" : "Mercado público",
                              systemImage: purchases.isSaving ? "arrow.triangle.2.circlepath" : "globe")
                    } else {
                        Label("Demostración", systemImage: "iphone")
                    }
                    Spacer()
                    Text(purchases.visibleHistory.count == 1 ? "1 registro" : "\(purchases.visibleHistory.count) registros")
                }
                .font(.caption).foregroundStyle(Palette.muted)
                if purchases.usesServer {
                    Text("Cualquier visitante puede ver las compras, las fechas y los importes.")
                        .font(.footnote).foregroundStyle(Palette.muted)
                }
                if purchases.usesServer, purchases.homeReady, let householdOrigin {
                    Menu {
                        Link("Abrir en el navegador", destination: householdOrigin)
                        ShareLink(item: householdOrigin) { Label("Compartir enlace", systemImage: "square.and.arrow.up") }
                    } label: { Label("Mercado en la web", systemImage: "globe") }
                }
            }
            .listRowBackground(Palette.ivory).listRowSeparator(.hidden)

            if !purchases.previous.history.isEmpty {
                Section {
                    NavigationLink("Archivo de este iPhone") {
                        List(purchases.previous.history) { record in
                            NavigationLink { PurchaseDetail(purchase: record) } label: {
                                LabeledContent(record.store, value: record.finishedAt.formatted(date: .abbreviated, time: .shortened))
                            }
                        }.navigationTitle("Archivo de este iPhone")
                    }
                } footer: { Text("Estos recibos se conservan en este iPhone. El archivo no modifica el inventario.") }
            }
            if purchases.usesServer && (!purchases.storageAvailable || purchases.syncMessage != nil) {
                Section {
                    if let message = purchases.syncMessage {
                        Label(message, systemImage: "wifi.exclamationmark")
                        Button("Reintentar") { purchases.reload() }
                    } else { ProgressView("Cargando compras…") }
                }.listRowBackground(Palette.porcelain)
            } else if !purchases.storageAvailable {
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
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(MarketActionStyle())
                    .disabled(!market.hasLoaded || purchases.isSaving || purchases.isReporting)
                    .accessibilityIdentifier("purchase-new")
                }.listRowBackground(Palette.ivory)
            }

            if purchases.storageAvailable {
                Section {
                    NavigationLink {
                        ReferenceLibrary(purchases: purchases, market: market)
                    } label: {
                        HStack {
                            Label("Códigos y marcas", systemImage: "barcode")
                            Spacer()
                            Text("\(purchases.ledger.references.count)").foregroundStyle(Palette.muted)
                        }
                    }.accessibilityIdentifier("purchase-references")
                    NavigationLink {
                        HouseholdReports(purchases: purchases, catalog: market.catalog)
                    } label: { Label("Consumo del hogar", systemImage: "clock.arrow.circlepath") }
                    .accessibilityIdentifier("purchase-intervals")
                    if !purchases.visibleHistory.isEmpty {
                        NavigationLink {
                            PurchaseStatisticsView(history: purchases.visibleHistory)
                        } label: {
                            Label("Estadísticas de compras", systemImage: "chart.bar")
                        }
                        .accessibilityIdentifier("purchase-stats")
                    }
                }.listRowBackground(Palette.porcelain)
            }

            if purchases.storageAvailable && !purchases.visibleHistory.isEmpty {
                Section("Historial") {
                    ForEach(purchases.visibleHistory) { purchase in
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
        .onChange(of: purchases.ledger.draft?.id) { _, _ in
            cartQuery = ""
            markedOnly = false
        }
        .safeAreaInset(edge: .bottom) {
            if purchases.storageAvailable, purchases.syncMessage == nil, let draft = purchases.ledger.draft {
                cartActions(draft)
            }
        }
        .scrollContentBackground(.hidden).background(Palette.ivory)
        .foregroundStyle(Palette.night)
        .navigationTitle("Compras").navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.ivory, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) { MarketWordmark() }
            ToolbarItem(placement: .topBarTrailing) {
                MarketSettingsLink(purchases: purchases, reminders: reminders, isDemo: isDemo)
            }
        }
        .sheet(item: $sheet) { action in
            switch action {
            case .start:
                NewPurchaseSheet(purchases: purchases, entries: purchases.inventory.shoppingEntries(in: market.catalog))
            case .scan:
                BarcodeSheet(purchases: purchases, market: market)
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
        .refreshable { await purchases.refresh() }
        .confirmationDialog("¿Descartar esta compra?", isPresented: $dismissDraft, titleVisibility: .visible) {
            Button("Descartar compra", role: .destructive) { purchases.discard() }
            Button("Volver", role: .cancel) {}
        } message: { Text("Se retirará el carrito de ambos iPhone. Los productos seguirán pendientes.") }
    }

    private func cartActions(_ draft: PurchaseDraft) -> some View {
        HStack(spacing: 10) {
            Button { sheet = .scan } label: {
                Label("Escanear", systemImage: "barcode.viewfinder")
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(MarketActionStyle(fill: Palette.olive))
            .accessibilityIdentifier("purchase-scan")
            Button { sheet = .receipt } label: {
                Label("Finalizar", systemImage: "checkmark.seal")
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(MarketActionStyle())
            .disabled(!draft.lines.contains(where: \.checked))
            .accessibilityLabel("Finalizar compra").accessibilityIdentifier("purchase-finish")
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.regularMaterial)
    }

    @ViewBuilder private func draftSections(_ draft: PurchaseDraft) -> some View {
        let checked = draft.lines.filter(\.checked).count
        let query = cartQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = draft.lines.filter { line in
            (!markedOnly || line.checked) &&
                (query.isEmpty || line.name.localizedStandardContains(query) || line.category.localizedStandardContains(query))
        }
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(draft.store).font(.system(.title2, design: .serif))
                Text("\(checked) de \(draft.lines.count) productos marcados").font(.subheadline).foregroundStyle(Palette.muted)
                ProgressView(value: Double(checked), total: Double(max(1, draft.lines.count)))
                    .tint(Palette.olive)
            }.padding(.vertical, 5)
            Button { sheet = .selectProduct } label: { Label("Añadir desde catálogo", systemImage: "plus.circle") }
                .accessibilityIdentifier("purchase-find")
            if !draft.lines.isEmpty {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
                    TextField("Buscar en esta compra", text: $cartQuery).autocorrectionDisabled()
                        .accessibilityIdentifier("purchase-filter")
                    if !cartQuery.isEmpty {
                        Button { cartQuery = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("Borrar búsqueda")
                    }
                }
                Toggle("Solo marcados · \(checked)", isOn: $markedOnly)
                    .tint(Palette.olive).accessibilityIdentifier("purchase-marked-only")
            }
        } header: {
            Text("Compra en curso").foregroundStyle(Palette.olive)
        }.listRowBackground(Color.white.opacity(0.75))
        if !draft.lines.isEmpty {
            Section("Marca lo que llevas") {
                if visible.isEmpty { Text("Sin productos para este filtro.").foregroundStyle(Palette.muted) }
                ForEach(visible) { line in
                    VStack(alignment: .leading) {
                        Button { purchases.toggleChecked(id: line.id) } label: {
                            Label(line.name, systemImage: line.checked ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(line.checked ? Palette.olive : Palette.night)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("purchase-check-\(line.id)")
                        .accessibilityValue(line.checked ? "Marcado" : "Sin marcar")
                        if let note = line.note {
                            Text(note).font(.footnote).foregroundStyle(Palette.muted)
                        }
                        ForEach(line.references) { reference in
                            HStack {
                                Label(reference.label, systemImage: "barcode").font(.footnote)
                                Spacer()
                                Button {
                                    purchases.removeScan(id: line.id, code: reference.barcode)
                                } label: { Image(systemName: "xmark.circle").frame(width: 44, height: 44) }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Retirar \(reference.label) de esta compra")
                            }
                        }
                        Stepper("Cantidad: \(line.quantity)", value: Binding {
                            purchases.ledger.draft?.lines.first(where: { $0.id == line.id })?.quantity ?? line.quantity
                        } set: { purchases.setQuantity(id: line.id, quantity: $0) }, in: max(1, line.references.count)...99)
                            .font(.subheadline).foregroundStyle(Palette.muted)
                    }.swipeActions {
                        Button("Retirar", role: .destructive) { purchases.remove(id: line.id) }
                    }
                }
            }.listRowBackground(Color.white.opacity(0.75))
        }
        Section {
            Button("Descartar compra", role: .destructive) { dismissDraft = true }
                .foregroundStyle(Palette.terracotta)
        } footer: {
            Text("Al finalizar, solo los productos marcados pasarán a En casa.")
        }.listRowBackground(Palette.ivory)
    }
}

@MainActor private func errorBinding(_ store: PurchaseStore) -> Binding<Bool> {
    Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })
}

@MainActor struct NewPurchaseSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var purchases: PurchaseStore
    let entries: [ShoppingEntry]
    let firstSelection: String?
    let onStarted: () -> Void
    @State private var store = "—"
    @State private var custom = ""
    private let other = ""
    init(purchases: PurchaseStore, entries: [ShoppingEntry], firstSelection: String? = nil,
         onStarted: @escaping () -> Void = {}) {
        self.purchases = purchases
        self.entries = entries
        self.firstSelection = firstSelection
        self.onStarted = onStarted
    }
    private var name: String { store == other ? custom.trimmingCharacters(in: .whitespacesAndNewlines) : store }
    var body: some View {
        NavigationStack {
            Form {
                Section("¿Dónde vas a comprar?") {
                    Picker("Tienda", selection: $store) {
                        Text("Elige una tienda").tag("—")
                        ForEach(purchases.settings.stores, id: \.self) { Text($0).tag($0) }
                        Text("Otra tienda").tag(other)
                    }.pickerStyle(.inline)
                    .onChange(of: purchases.settings.stores) { _, stores in
                        if store != other && !stores.contains(store) { store = "—" }
                    }
                    if store == other {
                        TextField("Nombre de la tienda", text: $custom)
                            .textInputAutocapitalization(.words)
                            .accessibilityIdentifier("purchase-custom-store")
                    }
                }
                Section {
                    LabeledContent("Pendientes", value: "\(entries.count)")
                } footer: {
                    Text("Marca lo que lleves en esta tienda. Los demás productos seguirán pendientes para la siguiente.")
                }
            }
            .scrollContentBackground(.hidden).background(Palette.ivory)
            .navigationTitle("Nueva compra").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Iniciar") {
                        guard purchases.start(store: name, entries: entries) else { return }
                        if let firstSelection { purchases.toggleChecked(id: firstSelection) }
                        let draftID = purchases.ledger.draft?.id
                        Task {
                            await purchases.waitForSync()
                            if draftID != nil && purchases.ledger.draft?.id == draftID {
                                onStarted()
                                dismiss()
                            }
                        }
                    }
                    .disabled(store == "—" || !purchases.homeReady || purchases.isSaving || purchases.isReporting || !(1...60).contains(name.count))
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
                ForEach(purchases.inventory.filtered(market.catalog, atHome: false).filtered(query: query).categories) { category in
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
                if purchases.inventory.filtered(market.catalog, atHome: false).filtered(query: query).products.isEmpty {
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
    @State private var chooseDate = false
    @State private var purchaseDate = Date.now
    @State private var reviewed: PurchaseDraft?
    private var receipt: PurchaseReceipt? { PurchaseReceipt(amount, currency: currency) }
    init(purchases: PurchaseStore) {
        self.purchases = purchases
        _reviewed = State(initialValue: purchases.ledger.draft)
    }
    var body: some View {
        NavigationStack {
            Form {
                if reviewed != purchases.ledger.draft && !purchases.isSaving {
                    Label("El carrito cambió. Vuelve a Compras para revisarlo.", systemImage: "exclamationmark.circle")
                        .foregroundStyle(Palette.terracotta)
                } else if let draft = purchases.ledger.draft {
                    Section {
                        LabeledContent("Tienda", value: draft.store)
                        LabeledContent("Productos marcados", value: "\(draft.lines.filter(\.checked).count)")
                        ForEach(draft.lines.filter(\.checked)) { item in
                            LabeledContent(item.name, value: "× \(item.quantity)")
                        }
                    } footer: {
                        Text("Solo los productos marcados pasarán a En casa.")
                        if purchases.usesServer {
                            Text("La tienda, la fecha y el total serán públicos.")
                        }
                    }
                }
                Section {
                    Button { chooseDate.toggle() } label: {
                        HStack {
                            Label("Elegir fecha y hora", systemImage: "calendar")
                            Spacer()
                            Image(systemName: chooseDate ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(chooseDate ? Palette.olive : Palette.muted)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(chooseDate ? "Activado" : "Desactivado")
                    .accessibilityIdentifier("purchase-custom-date")
                    if chooseDate {
                        DatePicker("Compra", selection: $purchaseDate, in: ...Date.now,
                                   displayedComponents: [.date, .hourAndMinute])
                            .datePickerStyle(.compact)
                            .accessibilityIdentifier("purchase-date")
                    }
                } footer: {
                    if chooseDate {
                        Text("Se guardará el \(purchaseDate.formatted(date: .abbreviated, time: .shortened)).")
                            .accessibilityIdentifier("purchase-date-summary")
                    } else {
                        Text("Se registrará la fecha y hora al pulsar Guardar.")
                    }
                }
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
                        guard let id = reviewed?.id, reviewed == purchases.ledger.draft,
                              purchases.finish(receipt: receipt, now: chooseDate ? purchaseDate : .now) else { return }
                        Task {
                            await purchases.waitForSync()
                            if purchases.ledger.history.contains(where: { $0.id == id }) { dismiss() }
                        }
                    }
                    .disabled(!purchases.homeReady || purchases.isSaving || purchases.isReporting ||
                              reviewed == nil || reviewed != purchases.ledger.draft ||
                              (!amount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && receipt == nil))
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
                LabeledContent("Fecha y hora", value: purchase.finishedAt.formatted(date: .abbreviated, time: .standard))
                if let receipt = purchase.receipt {
                    LabeledContent("Total", value: receipt.amount.formatted(.currency(code: receipt.currency.rawValue)))
                }
            }.listRowBackground(Color.white.opacity(0.75))
            Section("Productos comprados") {
                ForEach(purchase.lines) { line in
                    VStack(alignment: .leading, spacing: 6) {
                        LabeledContent(line.name, value: "\(line.quantity)")
                        if let note = line.note { Text(note).font(.footnote).foregroundStyle(Palette.muted) }
                        ForEach(line.references) { item in
                            Text(item.label).font(.subheadline.weight(.medium)).foregroundStyle(Palette.olive)
                            if item.label != item.id { Text(item.id).font(.caption.monospacedDigit()) }
                        }
                    }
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
