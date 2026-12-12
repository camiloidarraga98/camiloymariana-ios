import SwiftUI
import MercadoCore

@MainActor struct CatalogView: View {
    @Bindable var store: MercadoStore
    let isDemo: Bool
    let showList: () -> Void
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var search = ""
    @State private var selectedAisle: String?
    @State private var selectedKey: String?
    @State private var showingRows = false
    @State private var addRequest: AddRequest?
    private var searching: Bool { !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var filtered: Catalog { store.catalog.filtered(query: search, aisle: selectedAisle) }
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
            .refreshable { await store.refresh() }
        }
        .background(Palette.ivory)
        .foregroundStyle(Palette.night)
        .navigationTitle("Catálogo")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Buscar producto, p. ej. limón")
        .toolbar {
            ToolbarItem(placement: .principal) { MarketWordmark() }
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
    }

    private var statusBar: some View {
        HStack(spacing: 6) {
            if isDemo {
                Text("Modo demo").font(.caption.weight(.medium))
                    .accessibilityIdentifier("demo-label")
            }
            if store.usesSharedList {
                MarketConnection(store: store)
            }
            Spacer(minLength: 0)
            Button(action: showList) {
                Label("\(store.entries.count) en lista", systemImage: "basket")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Palette.porcelain, in: Capsule())
                    .frame(minHeight: 44)
            }
            .accessibilityLabel("Ver mi lista, \(store.pendingCount) pendientes")
            .accessibilityIdentifier("catalog-basket")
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
            ContentUnavailableView.search(text: search)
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
                    let selected = category.items.filter { store.contains($0.id) }.count
                    Button { selectedKey = category.key } label: {
                        CategoryTile(category: category, color: color, selected: selected)
                    }
                    .id(category.key)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("category-\(category.key)")
                    .accessibilityLabel(category.label)
                    .accessibilityValue("\(productCount(category.items.count)), \(selected) en la lista")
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
        CatalogRow(product: product, category: category, color: color, store: store)
            .padding(.leading, 12).padding(.trailing, 3).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(store.contains(product.id) ? color.opacity(0.08) : .clear)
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
    var body: some View {
        HStack(spacing: 4) {
            Button { store.toggleProduct(product, category: category.label) } label: {
                HStack(spacing: 8) {
                    Image(systemName: store.contains(product.id) ? "checkmark.circle.fill" : "plus.circle")
                        .font(.title2).foregroundStyle(color)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(product.name).fixedSize(horizontal: false, vertical: true).foregroundStyle(Palette.night)
                        if let note = product.note { Text(note).font(.caption).fixedSize(horizontal: false, vertical: true).foregroundStyle(Palette.muted) }
                    }
                    Spacer(minLength: 0)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(product.name), \(store.contains(product.id) ? "retirar de mi lista" : "añadir a mi lista")")
            .accessibilityIdentifier("product-\(product.id)")
            .disabled(store.isMutating || !store.listIsReady)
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
