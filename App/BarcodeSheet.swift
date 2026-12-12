import SwiftUI
import MercadoCore

@MainActor struct BarcodeSheet: View {
    enum Destination { case cart, list }
    let purchases: PurchaseStore
    let market: MercadoStore
    let destination: Destination
    @Environment(\.dismiss) private var dismiss
    @State private var stage = Stage.read

    private enum Stage {
        case read
        case associate(RetailBarcode)
        case confirmAdd(ProductReference)
        case saving
        case done(ProductReference)
        case error(String)
    }

    private var candidates: [ShoppingEntry] {
        scanCandidates(market: market, draft: destination == .cart ? purchases.ledger.draft : nil)
    }

    var body: some View {
        NavigationStack {
            Group {
                switch stage {
                case .read:
                    VStack(spacing: 0) {
                        Text(destination == .cart ? "Se marcará en la compra en curso."
                             : market.usesSharedList ? "Se marcará como comprado en la lista pública." : "Se marcará como comprado en Mi lista.")
                            .font(.footnote).foregroundStyle(Palette.muted)
                            .padding(.horizontal).padding(.top, 12)
                        BarcodeCapture(didRead: resolve)
                    }
                case .associate(let code):
                    ReferenceForm(code: code, options: candidates, original: nil, action: "Asociar y marcar") { reference in
                        apply(reference)
                    }
                case .confirmAdd(let reference):
                    ContentUnavailableView {
                        Label(reference.productName, systemImage: "cart.badge.plus")
                    } description: {
                        Text(market.usesSharedList
                             ? "No está en Mi lista. Al añadirlo aparecerá como comprado para todos."
                             : "El producto no está en Mi lista.")
                    } actions: {
                        Button("Añadir y marcar") { apply(reference, allowAdd: true) }
                            .buttonStyle(MarketActionStyle())
                            .accessibilityIdentifier("barcode-add")
                        Button("Escanear otro") { stage = .read }
                    }
                case .saving:
                    ProgressView("Guardando…")
                case .done(let reference):
                    VStack(spacing: 14) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 54))
                            .foregroundStyle(Palette.olive)
                        Text(reference.productName).font(.system(.title, design: .serif))
                            .accessibilityIdentifier("barcode-done")
                        Text(reference.label).font(.headline)
                        Text(destination == .cart ? "Marcado en la compra" : "Marcado en Mi lista")
                            .foregroundStyle(Palette.muted)
                        Button { stage = .read } label: {
                            Label("Escanear otro", systemImage: "barcode.viewfinder").frame(minHeight: 40)
                        }.buttonStyle(MarketActionStyle()).accessibilityIdentifier("barcode-next")
                    }
                    .padding().multilineTextAlignment(.center)
                case .error(let message):
                    ContentUnavailableView {
                        Label("No se pudo marcar", systemImage: "exclamationmark.circle")
                    } description: { Text(message) } actions: {
                        Button("Volver al lector") { stage = .read }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.ivory)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(saving)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                        .disabled(saving).accessibilityIdentifier("barcode-close")
                }
            }
        }.tint(Palette.night)
    }

    private var saving: Bool {
        if case .saving = stage { return true }
        return false
    }

    private var title: String {
        if case .associate = stage { return "Asociar código" }
        return destination == .cart ? "Escanear en la compra" : "Escanear en Mi lista"
    }

    private func resolve(_ code: RetailBarcode) {
        guard case .read = stage else { return }
        if let known = purchases.reference(for: code) {
            apply(known)
        } else {
            stage = .associate(code)
        }
    }

    private func apply(_ reference: ProductReference, allowAdd: Bool = false) {
        guard !saving else { return }
        guard let entry = candidates.first(where: { $0.id == reference.productID }) else {
            stage = .error("No encontramos el producto. Actualiza el catálogo o corrige la asociación en Compras → Códigos y marcas.")
            return
        }
        if destination == .cart {
            guard purchases.scan(reference, entry: entry) else { return reportSaveError() }
            stage = .saving
            Task {
                await purchases.waitForSync()
                if purchases.ledger.draft?.lines.contains(where: { $0.checked && $0.references.contains(reference) }) == true {
                    stage = .done(reference)
                } else { reportSaveError() }
            }
            return
        }
        if !allowAdd && !market.contains(reference.productID) {
            stage = .confirmAdd(reference)
            return
        }
        guard purchases.saveReference(reference) else { return reportSaveError() }
        stage = .saving
        Task {
            await purchases.waitForSync()
            guard purchases.reference(for: reference.barcode) == reference else { return reportSaveError() }
            if await market.markScanned(reference, allowAdd: allowAdd) {
                stage = .done(reference)
            } else {
                let reason = market.errorMessage ?? "Revisa la conexión y vuelve a intentarlo."
                market.errorMessage = nil
                stage = .error("La asociación se guardó. \(reason)")
            }
        }
    }

    private func reportSaveError() {
        stage = .error(purchases.error ?? "Revisa la compra y vuelve a intentarlo.")
        purchases.error = nil
    }
}

/// Local snapshots keep hidden products usable, without recreating them in the catalog.
@MainActor private func scanCandidates(market: MercadoStore, draft: PurchaseDraft?) -> [ShoppingEntry] {
    var seen: Set<String> = []
    var items = (draft?.lines ?? []).map { line in
        ShoppingEntry(product: Product(id: line.id, name: line.name, note: line.note),
                      category: line.category, quantity: line.quantity)
    }
    items.append(contentsOf: market.entries)
    for category in market.catalog.categories {
        items.append(contentsOf: category.items.map { ShoppingEntry(product: $0, category: category.label) })
    }
    return items.filter { seen.insert($0.id).inserted }
}

@MainActor private struct ReferenceForm: View {
    let code: RetailBarcode
    let options: [ShoppingEntry]
    let action: String
    let save: (ProductReference) -> Void
    @State private var productID: String?
    @State private var brand: String
    @State private var presentation: String
    @State private var query = ""

    init(code: RetailBarcode, options: [ShoppingEntry], original: ProductReference?,
         action: String, save: @escaping (ProductReference) -> Void) {
        self.code = code
        self.options = options
        self.action = action
        self.save = save
        _productID = State(initialValue: original?.productID)
        _brand = State(initialValue: original?.brand ?? "")
        _presentation = State(initialValue: original?.presentation ?? "")
    }

    private var chosen: ShoppingEntry? { options.first { $0.id == productID } }
    private var results: [ShoppingEntry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return options.filter { term.isEmpty || ($0.name + " " + $0.category).localizedStandardContains(term) }
    }
    private var reference: ProductReference? {
        guard let chosen else { return nil }
        return ProductReference(barcode: code, product: Product(id: chosen.id, name: chosen.name),
                                brand: brand, presentation: presentation)
    }

    var body: some View {
        List {
            Section {
                Label(code.value, systemImage: "barcode").monospacedDigit()
            } footer: { Text("En el mercado compartido, las marcas y los códigos son públicos.") }
            if let chosen {
                Section("Producto") {
                    Button { productID = nil; query = "" } label: {
                        HStack {
                            Text(chosen.name).font(.headline)
                            Spacer()
                            Text("Cambiar").font(.subheadline)
                        }
                    }
                }
                Section {
                    TextField("Marca, p. ej. Alpina", text: $brand)
                        .textInputAutocapitalization(.words).accessibilityIdentifier("barcode-brand")
                    TextField("Referencia, p. ej. Entera 1 L", text: $presentation)
                        .accessibilityIdentifier("barcode-presentation")
                } header: { Text("Detalles opcionales") } footer: {
                    if reference == nil {
                        Text("Usa hasta 60 caracteres para la marca y 80 para la referencia.")
                    }
                }
                Button {
                    if let reference { save(reference) }
                } label: {
                    Text(action).frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(MarketActionStyle()).disabled(reference == nil)
                .listRowBackground(Color.clear).accessibilityIdentifier("barcode-associate")
            } else {
                Section("Elige el producto") {
                    TextField("Buscar en la lista y el catálogo", text: $query)
                        .accessibilityIdentifier("barcode-product-search")
                    if results.isEmpty {
                        Text("No hay coincidencias. Puedes añadir el producto en Catálogo.")
                            .foregroundStyle(Palette.muted)
                    }
                    ForEach(results) { item in
                        Button { productID = item.id } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.name).font(.body.weight(.medium))
                                Text(item.category).font(.caption).foregroundStyle(Palette.muted)
                            }.frame(minHeight: 44)
                        }.accessibilityIdentifier("barcode-product-\(item.id)")
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden).background(Palette.ivory)
    }
}

@MainActor struct ReferenceLibrary: View {
    let purchases: PurchaseStore
    let market: MercadoStore
    @State private var query = ""
    @State private var editing: ProductReference?
    @State private var removing: ProductReference?
    private var matches: [ProductReference] {
        purchases.ledger.references.filter { item in
            query.isEmpty || [item.productName, item.brand, item.presentation, item.id]
                .joined(separator: " ").localizedStandardContains(query)
        }.sorted { $0.productName.localizedStandardCompare($1.productName) == .orderedAscending }
    }

    var body: some View {
        List {
            if purchases.ledger.references.isEmpty {
                ContentUnavailableView("Aún no hay códigos", systemImage: "barcode.viewfinder",
                                       description: Text("Escanea desde Mi lista o una compra en curso para asociar una marca."))
                    .listRowBackground(Palette.ivory)
            } else if matches.isEmpty {
                ContentUnavailableView.search(text: query).listRowBackground(Palette.ivory)
            } else {
                Section {
                    ForEach(matches) { item in
                        Button { editing = item } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.productName).font(.headline)
                                if item.label != item.id { Text(item.label).font(.subheadline) }
                                Label(item.id, systemImage: "barcode")
                                    .font(.caption.monospacedDigit()).foregroundStyle(Palette.muted)
                            }.padding(.vertical, 5)
                        }
                        .swipeActions {
                            Button("Desvincular", role: .destructive) { removing = item }
                        }
                    }
                } footer: {
                    Text("Toca una referencia para editarla. Las compras guardadas conservan su información original.")
                }.listRowBackground(Palette.porcelain)
            }
        }
        .searchable(text: $query, prompt: "Producto, marca o código")
        .scrollContentBackground(.hidden).background(Palette.ivory)
        .navigationTitle("Códigos y marcas").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { item in
            NavigationStack {
                ReferenceForm(code: item.barcode, options: scanCandidates(market: market, draft: purchases.ledger.draft),
                              original: item, action: "Guardar cambios") { revised in
                    if purchases.saveReference(revised, replacing: item) { editing = nil }
                }
                .navigationTitle("Editar referencia").navigationBarTitleDisplayMode(.inline)
                .alert("No se pudo guardar", isPresented: Binding(
                    get: { purchases.error != nil }, set: { if !$0 { purchases.error = nil } }
                )) {
                    Button("Entendido") { purchases.error = nil }
                } message: { Text(purchases.error ?? "") }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { editing = nil } }
                }
            }
        }
        .confirmationDialog("¿Desvincular este código?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { item in
            Button("Desvincular de \(item.productName)", role: .destructive) { purchases.forgetReference(item) }
        } message: { _ in Text("El historial y las demás marcas se conservarán.") }
    }
}
