import SwiftUI
import MercadoCore

@MainActor struct CatalogView: View {
    @Bindable var store: MercadoStore
    let purchases: PurchaseStore
    let reminders: CarullaReminders
    let link: HouseholdLink
    let isDemo: Bool
    let showPurchases: () -> Void
    @State private var starting = false
    @State private var openedCart = false
    @State private var firstSelection: String?
    @State private var atHome = false
    @State private var dismissedReport: UUID?
    private var selected: Set<String> {
        Set(purchases.ledger.draft?.lines.filter(\.checked).map(\.id) ?? [])
    }
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var search = ""
    @State private var selectedAisle: String?
    @State private var selectedKey: String?
    @State private var showingRows = false
    @State private var addRequest: AddRequest?
    private var searching: Bool { !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var filtered: Catalog {
        let catalog = store.catalog.filtered(query: search, aisle: selectedAisle)
        return purchases.homeReady ? purchases.inventory.filtered(catalog, atHome: atHome) : catalog
    }
    private var canAdd: Bool {
        store.hasLoaded && !store.catalog.categories.isEmpty && !store.isMutating && !store.isLoading
    }
    private var columns: [GridItem] {
        if textSize.isAccessibilitySize { return [GridItem(.flexible())] }
        return [GridItem(.adaptive(minimum: 136, maximum: 235), spacing: 12)]
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if !searching && selectedKey == nil {
                        BrandHeader(subtitle: "de la casa")
                    }
                    statusBar
                    filters.id("catalog-controls")
                    content
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: selectedKey) { old, current in
                if let old, current == nil, !showingRows, !searching {
                    proxy.scrollTo(old, anchor: .center)
                } else {
                    proxy.scrollTo("catalog-controls", anchor: .top)
                }
            }
            .onChange(of: search) { _, _ in proxy.scrollTo("catalog-controls", anchor: .top) }
            .refreshable { await purchases.refresh(); await store.refresh() }
        }
        .background(Palette.ivory)
        .foregroundStyle(Palette.night)
        .safeAreaInset(edge: .bottom) { depletionNotice }
        .navigationTitle("Mercado")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Buscar producto, p. ej. limón")
        .toolbar {
            ToolbarItem(placement: .principal) { MarketWordmark() }
            ToolbarItem(placement: .topBarLeading) {
                MarketSettingsLink(purchases: purchases, reminders: reminders, isDemo: isDemo)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    let key = selectedKey ?? filtered.categories.first?.key ?? store.catalog.categories.first?.key ?? ""
                    addRequest = AddRequest(categoryKey: key)
                } label: {
                    Image(systemName: "plus").font(.headline)
                        .frame(width: 34, height: 34).background(Palette.champagne, in: Circle())
                }
                .accessibilityLabel("Añadir producto al catálogo")
                .disabled(!canAdd)
            }
        }
        .toolbarBackground(Palette.ivory, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .sheet(item: $addRequest) { request in
            AddProductView(store: store, initialCategory: request.categoryKey, isDemo: isDemo)
        }
        .sheet(isPresented: $starting, onDismiss: {
            if openedCart { openedCart = false; showPurchases() }
        }) {
            NewPurchaseSheet(purchases: purchases, entries: purchases.inventory.shoppingEntries(in: store.catalog),
                             firstSelection: firstSelection) { openedCart = true }
        }
        .alert("Revisa el hogar", isPresented: Binding(get: { !starting && purchases.error != nil },
            set: { if !$0 { purchases.error = nil } })) {
            Button("Entendido") { purchases.error = nil }
        } message: { Text(purchases.error ?? "") }
        .onChange(of: atHome) { _, _ in selectedKey = nil }
        .onChange(of: filtered.categories.map(\.key)) { _, keys in
            if let selectedKey, !keys.contains(selectedKey) { self.selectedKey = nil }
        }
    }

    private func newPurchase(_ id: String? = nil) {
        firstSelection = id
        starting = true
    }

    @ViewBuilder private var statusBar: some View {
        if isDemo {
            Text("Modo demo").font(.caption.weight(.medium)).accessibilityIdentifier("demo-label")
        }
        if !purchases.homeReady {
            MarketConnectionView(link: link, purchases: purchases)
        } else {
            let total = store.catalog.products.count
            let stocked = store.catalog.products.filter { purchases.inventory.has($0.id) }.count
            Picker("Estado en casa", selection: $atHome) {
                Text("Pendientes · \(total - stocked)").tag(false)
                Text("En casa · \(stocked)").tag(true)
            }.pickerStyle(.segmented).accessibilityIdentifier("market-sections")
            if purchases.usesServer {
                Label("Mercado público · Cualquiera puede ver y editar el carrito.", systemImage: "globe")
                    .font(.footnote).foregroundStyle(Palette.muted)
            }
            Button {
                if purchases.ledger.draft == nil { newPurchase() } else { showPurchases() }
            } label: {
                if let draft = purchases.ledger.draft {
                    Label("\(draft.store) · \(draft.lines.filter(\.checked).count) marcados", systemImage: "cart")
                        .frame(maxWidth: .infinity)
                } else {
                    Label("Nueva compra", systemImage: "cart.badge.plus").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(MarketActionStyle())
            .disabled(!store.hasLoaded || purchases.isSaving || purchases.isReporting)
            .accessibilityIdentifier("market-purchase")
        }
    }

    @ViewBuilder private var depletionNotice: some View {
        if purchases.homeReady, let last = purchases.inventory.reports.last,
           last.id != dismissedReport, purchases.canUndo(last) {
            HStack(spacing: 10) {
                let name = store.catalog.products.first { $0.id == last.productID }?.name ?? last.productID
                Text("Se acabó · \(name)").font(.subheadline)
                Spacer(minLength: 4)
                Button("Deshacer") { Task { await purchases.undoEmpty(id: last.id) } }
                    .font(.subheadline.bold()).frame(minHeight: 44)
                    .accessibilityIdentifier("undo-empty")
                    .disabled(purchases.isSaving || purchases.isReporting)
                Button { dismissedReport = last.id } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }.accessibilityLabel("Cerrar aviso de agotamiento")
            }
            .padding(.leading, 16).foregroundStyle(.white).tint(.white)
            .background(Palette.night, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 16).padding(.bottom, 8)
        }
    }

    private var filters: some View {
        HStack(spacing: 6) {
            if selectedKey != nil && !searching {
                Button { selectedKey = nil } label: {
                    Label("Volver a categorías", systemImage: "arrow.left")
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
                .accessibilityIdentifier("browse-categories")
                Spacer(minLength: 0)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        aisleButton("Todo", value: nil, color: Palette.night)
                        ForEach(store.catalog.aisles) { aisle in
                            aisleButton(Palette.aisleTitle(aisle.label), value: aisle.label, color: Palette.aisle(aisle.label))
                        }
                    }
                }
            }
            if !searching {
                Button {
                    showingRows.toggle()
                    selectedKey = nil
                } label: {
                    Image(systemName: showingRows ? "square.grid.2x2" : "list.bullet")
                        .frame(width: 44, height: 44)
                        .background(Palette.porcelain, in: RoundedRectangle(cornerRadius: 12))
                }
                .accessibilityLabel(showingRows ? "Ver tarjetas" : "Ver filas")
                .accessibilityIdentifier("catalog-layout")
            }
        }.buttonStyle(.plain)
    }

    private func aisleButton(_ label: String, value: String?, color: Color) -> some View {
        let active = selectedAisle == value
        return Button {
            selectedAisle = value
            selectedKey = nil
        } label: {
            Text(label).font(.subheadline.weight(.medium))
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(active ? color : Palette.porcelain, in: Capsule())
                .foregroundStyle(active ? .white : color)
        }
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("aisle-\(label)")
    }

    @ViewBuilder private var content: some View {
        if store.isLoading && !store.hasLoaded {
            ProgressView("Cargando catálogo…").frame(maxWidth: .infinity)
        } else if !store.hasLoaded {
            ContentUnavailableView {
                Label("Catálogo no disponible", systemImage: "wifi.exclamationmark")
            } description: {
                Text("Revisa tu conexión y vuelve a intentarlo.")
            } actions: {
                Button("Reintentar") { Task { await store.refresh() } }
            }
        } else if filtered.aisles.isEmpty {
            if searching { ContentUnavailableView.search(text: search) }
            else {
                ContentUnavailableView(atHome ? "Nada en casa en esta sección" : "Sin pendientes en esta sección",
                                       systemImage: atHome ? "house" : "checkmark.circle")
            }
        } else {
            ForEach(filtered.aisles) { aisle in
                if selectedKey == nil && !searching && !showingRows {
                    shelf(aisle)
                } else {
                    ForEach(aisle.categories) { category in
                        if searching || showingRows || selectedKey == category.key {
                            productGroup(category, in: aisle)
                        }
                    }
                }
            }
        }
    }

    private func shelf(_ aisle: Aisle) -> some View {
        let color = Palette.aisle(aisle.label)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(aisle.label).font(.system(.title2, design: .serif)).foregroundStyle(color)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text(productCount(aisle.categories.flatMap(\.items).count))
                    .font(.caption).foregroundStyle(Palette.muted)
            }
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(aisle.categories) { category in
                    let selected = category.items.filter { self.selected.contains($0.id) }.count
                    Button { selectedKey = category.key } label: {
                        CategoryTile(category: category, color: color, selected: selected)
                    }
                    .id(category.key)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("category-\(category.key)")
                    .accessibilityLabel(category.label)
                    .accessibilityValue("\(productCount(category.items.count)), \(selected) en el carrito")
                }
            }
        }.padding(.bottom, 6)
    }

    private func productGroup(_ category: MercadoCore.Category, in aisle: Aisle) -> some View {
        let color = Palette.aisle(aisle.label)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                MarketArt(key: category.key, size: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text(category.label).font(.system(.title3, design: .serif))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(productCount(category.items.count)).font(.caption).foregroundStyle(Palette.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).background(color.opacity(0.10))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            if widthClass == .regular && !textSize.isAccessibilitySize {
                ForEach(ProductPair.rows(category.items)) { pair in
                    HStack(spacing: 0) {
                        productCell(pair.first, category: category, color: color)
                        Divider()
                        if let second = pair.second {
                            productCell(second, category: category, color: color)
                        } else {
                            Color.clear.frame(maxWidth: .infinity).accessibilityHidden(true)
                        }
                    }
                    Divider()
                }
            } else {
                ForEach(category.items) { product in
                    productCell(product, category: category, color: color)
                    Divider()
                }
            }
            Button { addRequest = AddRequest(categoryKey: category.key) } label: {
                Label("Añadir producto", systemImage: "plus")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 50)
            }
            .foregroundStyle(color)
            .accessibilityIdentifier("add-\(category.key)")
            .disabled(!canAdd)
        }
        .background(Palette.porcelain)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.line).allowsHitTesting(false) }
    }

    private func productCell(_ product: Product, category: MercadoCore.Category, color: Color) -> some View {
        CatalogRow(product: product, category: category, color: color, store: store,
                   purchases: purchases, startBuying: { newPurchase(product.id) }, selected: selected.contains(product.id))
            .padding(.leading, 12).padding(.trailing, 3).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected.contains(product.id) ? color.opacity(0.08) : .clear)
    }
}

private func productCount(_ count: Int) -> String {
    count == 1 ? "1 producto" : "\(count) productos"
}

private struct CategoryTile: View {
    let category: MercadoCore.Category
    let color: Color
    let selected: Int
    @ScaledMetric(relativeTo: .subheadline) private var labelHeight: CGFloat = 40

    var body: some View {
        VStack(spacing: 6) {
            MarketArt(key: category.key, size: 80)
            Text(category.label).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: labelHeight, alignment: .top)
            Text(productCount(category.items.count)).font(.caption).foregroundStyle(Palette.muted)
        }
        .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 14)
        .frame(maxWidth: .infinity)
        .background(Palette.porcelain, in: RoundedRectangle(cornerRadius: 15))
        .overlay {
            RoundedRectangle(cornerRadius: 15).strokeBorder(selected > 0 ? color : Palette.line)
        }
        .overlay(alignment: .topLeading) {
            if selected > 0 {
                Label("\(selected)", systemImage: "checkmark").font(.caption2.bold())
                    .foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 4)
                    .background(color, in: Capsule()).padding(7)
            }
        }
        .contentShape(Rectangle())
    }
}

private struct ProductPair: Identifiable {
    var id: Product.ID { first.id }
    let first: Product
    let second: Product?

    static func rows(_ products: [Product]) -> [Self] {
        stride(from: 0, to: products.count, by: 2).map { index in
            Self(first: products[index], second: index + 1 < products.count ? products[index + 1] : nil)
        }
    }
}

private struct AddRequest: Identifiable {
    let id = UUID()
    let categoryKey: String
}

@MainActor private struct CatalogRow: View {
    let product: Product
    let category: MercadoCore.Category
    let color: Color
    @Bindable var store: MercadoStore
    let purchases: PurchaseStore
    let startBuying: () -> Void
    let selected: Bool
    var body: some View {
        let atHome = purchases.inventory.has(product.id)
        HStack(spacing: 4) {
            Button {
                if atHome {
                    Task { await purchases.reportEmpty(productID: product.id) }
                } else if purchases.ledger.draft == nil {
                    startBuying()
                } else {
                    purchases.add(product, category: category.label)
                    purchases.toggleChecked(id: product.id)
                }
            } label: {
                HStack(spacing: 10) {
                    if purchases.homeReady {
                        Image(systemName: atHome ? "house.fill" : selected ? "checkmark.circle.fill" : "circle")
                            .font(.title3).foregroundStyle(atHome ? Palette.olive : color)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(product.name).fixedSize(horizontal: false, vertical: true).foregroundStyle(Palette.night)
                        if let note = product.note { Text(note).font(.caption).foregroundStyle(Palette.muted) }
                        if selected { Text("En el carrito").font(.caption.bold()).foregroundStyle(color) }
                    }
                    Spacer(minLength: 0)
                    if atHome {
                        Text("Se acabó").font(.subheadline.bold()).foregroundStyle(Palette.terracotta)
                            .padding(8).background(Palette.terracotta.opacity(0.09), in: Capsule())
                    }
                }
                .frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(product.name)
            .accessibilityValue(atHome ? "En casa. Se acabó" : selected ? "En el carrito" : "Pendiente")
            .accessibilityIdentifier("product-\(product.id)")
            .disabled(!purchases.homeReady || purchases.isReporting || purchases.isSaving)
            Menu {
                Button(role: .destructive) {
                    Task { await store.hideProduct(product) }
                } label: { Label("Quitar del catálogo", systemImage: "eye.slash") }
            } label: {
                Image(systemName: "ellipsis").font(.body.weight(.medium))
                    .foregroundStyle(Palette.muted).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Opciones de \(product.name)")
            .accessibilityIdentifier("menu-\(product.id)")
            .disabled(store.isMutating || store.isLoading)
        }
    }
}
