import SwiftUI
import MercadoCore

@MainActor struct CatalogView: View {
    @Bindable var store: MercadoStore
    let isDemo: Bool
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var textSize
    private var useGrid: Bool { widthClass == .regular && !textSize.isAccessibilitySize }
    @State private var search = ""
    @State private var selectedAisle: String?
    @State private var addRequest: AddRequest?
    private var filtered: Catalog { store.catalog.filtered(query: search, aisle: selectedAisle) }
    var body: some View {
        List {
            Section {
                BrandHeader(subtitle: "El mercado de la casa")
                if isDemo {
                    Label("Modo demo · cambios de ejemplo", systemImage: "sparkles")
                        .font(.caption).foregroundStyle(Palette.muted)
                        .accessibilityIdentifier("demo-label")
                }
                if store.usesSharedList { MarketConnection(store: store) }
                aislePicker
            }
            .listRowBackground(Palette.ivory)
            .listRowSeparator(.hidden)

            if store.isLoading && !store.hasLoaded {
                ProgressView("Cargando catálogo…").frame(maxWidth: .infinity)
                    .listRowBackground(Palette.ivory)
            } else if !store.hasLoaded {
                ContentUnavailableView {
                    Label("El catálogo no está disponible", systemImage: "wifi.exclamationmark")
                } description: {
                    Text("Revisa tu conexión y vuelve a intentarlo.")
                } actions: {
                    Button("Reintentar") { Task { await store.refresh() } }
                }
                .listRowBackground(Palette.ivory)
            } else if filtered.aisles.isEmpty {
                ContentUnavailableView.search(text: search)
                    .listRowBackground(Palette.ivory)
            } else {
                ForEach(filtered.aisles) { aisle in
                    ForEach(aisle.categories) { category in
                        Section {
                            if useGrid {
                                // A single native List keeps navigation, search and scrolling in the same view hierarchy.
                                ForEach(ProductPair.rows(category.items)) { pair in
                                    HStack(alignment: .center, spacing: 12) {
                                        gridCell(pair.first, category: category, aisle: aisle.label)
                                        if let second = pair.second {
                                            gridCell(second, category: category, aisle: aisle.label)
                                        } else {
                                            Color.clear.frame(maxWidth: .infinity).accessibilityHidden(true)
                                        }
                                    }
                                    .listRowSeparator(.hidden)
                                    .listRowBackground(Palette.ivory)
                                }
                            } else {
                                ForEach(category.items) { product in
                                    CatalogRow(product: product, category: category, color: Palette.aisle(aisle.label), store: store)
                                }
                            }
                            Button {
                                addRequest = AddRequest(categoryKey: category.key)
                            } label: {
                                Label("Añadir producto", systemImage: "plus")
                                    .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                            }
                            .foregroundStyle(Palette.aisle(aisle.label))
                            .accessibilityIdentifier("add-\(category.key)")
                            .disabled(store.isMutating || store.isLoading)
                        } header: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(Palette.aisleTitle(aisle.label).uppercased()).font(.caption2.weight(.semibold)).tracking(1.4)
                                Text(category.label).font(.system(.title3, design: .serif))
                            }
                            .foregroundStyle(Palette.aisle(aisle.label))
                            .textCase(nil).padding(.top, 8)
                        }
                        .listRowBackground(Color.white.opacity(0.75))
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.ivory)
        .listStyle(.insetGrouped)
        .foregroundStyle(Palette.night)
        .navigationTitle("Catálogo")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar productos")
        .refreshable { await store.refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { addRequest = AddRequest(categoryKey: store.catalog.categories.first?.key ?? "") } label: {
                    Image(systemName: "plus").frame(minWidth: 32, minHeight: 32)
                }
                .accessibilityLabel("Añadir producto al catálogo")
                .disabled(!store.hasLoaded || store.catalog.categories.isEmpty || store.isMutating || store.isLoading)
            }
        }
        .toolbarBackground(Palette.ivory, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .sheet(item: $addRequest) { request in
            AddProductView(store: store, initialCategory: request.categoryKey, isDemo: isDemo)
        }
    }
    private func gridCell(_ product: Product, category: MercadoCore.Category, aisle: String) -> some View {
        CatalogRow(product: product, category: category, color: Palette.aisle(aisle), store: store)
            .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.76), in: RoundedRectangle(cornerRadius: 13))
            .overlay {
                RoundedRectangle(cornerRadius: 13).strokeBorder(Palette.aisle(aisle).opacity(0.20))
                    .allowsHitTesting(false)
            }
    }
    private var aislePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                aisleButton("Todo", value: nil, color: Palette.night)
                ForEach(store.catalog.aisles) { aisle in
                    aisleButton(Palette.aisleTitle(aisle.label), value: aisle.label, color: Palette.aisle(aisle.label))
                }
            }.padding(.vertical, 4)
        }
    }
    private func aisleButton(_ label: String, value: String?, color: Color) -> some View {
        let active = selectedAisle == value
        return Button { selectedAisle = value } label: {
            Text(label).font(.subheadline.weight(.medium))
                .padding(.horizontal, 18).frame(minHeight: 44)
                .background(active ? color : color.opacity(0.10), in: Capsule())
                .foregroundStyle(active ? .white : color)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("aisle-\(label)")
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
        HStack(spacing: 8) {
            Button { store.toggleProduct(product, category: category.label) } label: {
                HStack(spacing: 12) {
                    Image(systemName: store.contains(product.id) ? "checkmark.circle.fill" : "plus.circle")
                        .font(.title3).foregroundStyle(color)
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
