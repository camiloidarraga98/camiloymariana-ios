import SwiftUI
import MercadoCore

@MainActor struct PurchasesView: View {
    @Bindable var purchases: PurchaseStore
    @Bindable var market: MercadoStore
    let reminders: CarullaReminders
    @State private var sheet: ActionSheet?
    @State private var dismissDraft = false
    @State private var importPrevious = false
    private enum ActionSheet: String, Identifiable {
        case start, importList, selectProduct, scan, receipt
        var id: String { rawValue }
    }

    var body: some View {
        List {
            Section {
                BrandHeader(title: "Mis", subtitle: "compras")
                    .listRowInsets(EdgeInsets())
                HStack {
                    if purchases.usesServer {
                        Label(purchases.isSaving ? "Guardando…" : "Compras públicas",
                              systemImage: purchases.isSaving ? "arrow.triangle.2.circlepath" : "globe")
                    } else {
                        Label("Demostración", systemImage: "iphone")
                    }
                    Spacer()
                    Text(purchases.ledger.history.count == 1 ? "1 registro" : "\(purchases.ledger.history.count) registros")
                }
                .font(.caption).foregroundStyle(Palette.muted)
            }
            .listRowBackground(Palette.ivory).listRowSeparator(.hidden)

            if purchases.storageAvailable && purchases.hasPrevious {
                Section {
                    Button("Compartir compras anteriores de este iPhone") { importPrevious = true }
                        .disabled(purchases.isSaving)
                } footer: { Text("Tus registros anteriores siguen siendo privados hasta que los compartas.") }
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
                    importButton
                    Button { sheet = .start } label: {
                        Label("Nueva compra", systemImage: "cart.badge.plus")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.bordered)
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
                    if !purchases.ledger.history.isEmpty {
                        NavigationLink {
                            PurchaseStatisticsView(history: purchases.ledger.history)
                        } label: {
                            Label("Estadísticas de compras", systemImage: "chart.bar")
                        }
                        .accessibilityIdentifier("purchase-stats")
                    }
                }.listRowBackground(Palette.porcelain)
            }

            if purchases.storageAvailable && !purchases.ledger.history.isEmpty {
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
            case .importList:
                PurchaseImportSheet(purchases: purchases, market: market)
            case .scan:
                BarcodeSheet(purchases: purchases, market: market, destination: .cart)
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
        .confirmationDialog("¿Publicar las compras anteriores?", isPresented: $importPrevious, titleVisibility: .visible) {
            Button("Compartir con todos") { purchases.importPrevious() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Cualquier visitante verá el carrito, tiendas, fechas, importes, notas, códigos y marcas. Se conservará la copia original.")
        }
        .confirmationDialog("¿Descartar esta compra?", isPresented: $dismissDraft, titleVisibility: .visible) {
            Button("Descartar compra", role: .destructive) { purchases.discard() }
            Button("Volver", role: .cancel) {}
        } message: { Text("Se retirará el carrito de todos los dispositivos. «Mi lista» no cambiará.") }
    }

    private var importButton: some View {
        Button { sheet = .importList } label: {
            Label("Importar de Mi lista", systemImage: "checklist")
                .font(.headline).frame(maxWidth: .infinity, minHeight: 40)
        }
        .buttonStyle(MarketActionStyle())
        .disabled((market.entries.isEmpty && !market.hasPreviousList) || market.isMutating)
        .accessibilityIdentifier("purchase-import")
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
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(draft.store).font(.system(.title2, design: .serif))
                Text("\(checked) de \(draft.lines.count) productos marcados").font(.subheadline).foregroundStyle(Palette.muted)
                ProgressView(value: Double(checked), total: Double(max(1, draft.lines.count)))
                    .tint(Palette.olive)
            }.padding(.vertical, 5)
            importButton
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
            Text("Solo se guardan los productos marcados. Esta compra no cambia «Mi lista».")
        }.listRowBackground(Palette.ivory)
    }
}

@MainActor private func errorBinding(_ store: PurchaseStore) -> Binding<Bool> {
    Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })
}

@MainActor struct PurchaseImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    let purchases: PurchaseStore
    var onImported: () -> Void
    @State private var current: PurchaseSelection
    @State private var previous: PurchaseSelection
    @State private var scans: [String: [ProductReference]]
    @State private var usePrevious: Bool
    @State private var store: String
    @State private var custom: String

    init(purchases: PurchaseStore, market: MercadoStore, onImported: @escaping () -> Void = {}) {
        self.purchases = purchases
        self.onImported = onImported
        let place = purchases.ledger.draft?.store ?? PurchaseStore.suggestedStores[0]
        let preset = PurchaseStore.suggestedStores.contains(place)
        _store = State(initialValue: preset ? place : "")
        _custom = State(initialValue: preset ? "" : place)
        _current = State(initialValue: PurchaseSelection(market.entries))
        _previous = State(initialValue: PurchaseSelection(market.previousEntries))
        _scans = State(initialValue: market.listReferences)
        _usePrevious = State(initialValue: market.entries.isEmpty && market.hasPreviousList)
    }

    private var name: String { store.isEmpty ? custom.trimmingCharacters(in: .whitespacesAndNewlines) : store }

    var body: some View {
        NavigationStack {
            List {
                Section("Tienda de esta compra") {
                    Picker("Tienda", selection: $store) {
                        ForEach(PurchaseStore.suggestedStores, id: \.self) { Text($0).tag($0) }
                        Text("Otra tienda").tag("")
                    }.accessibilityIdentifier("import-store")
                    if store.isEmpty {
                        TextField("Nombre de la tienda", text: $custom)
                            .textInputAutocapitalization(.words)
                            .accessibilityIdentifier("import-custom-store")
                    }
                }
                if !previous.items.isEmpty {
                    Section {
                        Picker("Lista de origen", selection: $usePrevious) {
                            Text("Mi lista").tag(false)
                            Text("Lista anterior del iPhone").tag(true)
                        }
                    } footer: {
                        Text("Los productos elegidos se copiarán a la compra pública. La lista anterior se conservará en este iPhone.")
                    }
                }
                ImportRows(selection: usePrevious ? $previous : $current, draft: purchases.ledger.draft)
            }
            .scrollContentBackground(.hidden).background(Palette.ivory)
            .navigationTitle("Importar de Mi lista").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                let selection = usePrevious ? previous : current
                VStack(spacing: 8) {
                    Text("\(selection.selectedIDs.count) de \(selection.items.count) seleccionados")
                        .font(.subheadline.weight(.medium))
                    Button {
                        if purchases.importSelection(selection, store: name, scans: usePrevious ? [:] : scans) {
                            dismiss()
                            onImported()
                        }
                    } label: {
                        Label("Importar a la compra", systemImage: "cart.badge.plus")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(MarketActionStyle())
                    .disabled(selection.selectedIDs.isEmpty || !(1...60).contains(name.count))
                    .accessibilityIdentifier("import-confirm")
                }
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(.regularMaterial)
            }
            .alert("No se pudo importar", isPresented: errorBinding(purchases)) {
                Button("Entendido") { purchases.error = nil }
            } message: { Text(purchases.error ?? "") }
        }.tint(Palette.night)
    }
}

private struct ImportRows: View {
    @Binding var selection: PurchaseSelection
    let draft: PurchaseDraft?
    var body: some View {
        Section {
            Menu {
                Button("Toda la lista") { selection.select() }
                Button("Solo comprados") { selection.select(bought: true) }
                Button("Solo pendientes") { selection.select(bought: false) }
                Button("Ninguno") { selection.clear() }
            } label: {
                HStack {
                    Label("Seleccionar productos", systemImage: "checklist")
                    Spacer()
                    Image(systemName: "chevron.down").font(.caption)
                }
            }
            .accessibilityIdentifier("import-choose")
            if selection.items.isEmpty {
                Text("Esta lista está vacía.").foregroundStyle(Palette.muted)
            }
            ForEach(selection.items) { item in
                let selected = selection.selectedIDs.contains(item.id)
                Button { selection.toggle(item.id) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.title2).foregroundStyle(selected ? Palette.olive : Palette.muted)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name).font(.body.weight(.medium))
                            Text(item.isBought ? "Comprado" : "Pendiente")
                                .font(.caption).foregroundStyle(item.isBought ? Palette.olive : Palette.muted)
                            if let existing = draft?.lines.first(where: { $0.id == item.id }) {
                                Text("Ya en el carrito · \(existing.quantity) ud.").font(.caption).foregroundStyle(Palette.muted)
                            }
                        }
                        Spacer()
                        Text("×\(item.quantity)").monospacedDigit()
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("import-item-\(item.id)")
            }
        } header: {
            Text("Se conservan las marcas de comprado")
        } footer: {
            Text(draft == nil ? "Se copiarán los productos elegidos. Mi lista seguirá igual."
                 : "Los productos repetidos conservan la cantidad del carrito. La tienda elegida se aplica a toda esta compra.")
        }.listRowBackground(Palette.porcelain)
    }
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
                    } footer: {
                        Text(purchases.usesServer
                             ? "Cualquiera podrá ver la tienda, la fecha, el total y los productos marcados. Mi lista seguirá igual."
                             : "Solo se guardarán los productos marcados. Mi lista seguirá igual.")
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
                    .disabled(purchases.isSaving || reviewed == nil || reviewed != purchases.ledger.draft ||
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
