import SwiftUI
import MercadoCore

@MainActor struct ShoppingListView: View {
    @Bindable var store: MercadoStore
    let browseCatalog: () -> Void
    @State private var search = ""
    private var visible: [ShoppingEntry] {
        let term = search.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es_CO"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return store.entries.filter {
            term.isEmpty || ($0.name + " " + $0.category + " " + ($0.note ?? ""))
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es_CO"))
                .contains(term)
        }
    }
    var body: some View {
        List {
            Section {
                BrandHeader(subtitle: "Lo que hace falta, a mano")
                ViewThatFits(in: .horizontal) {
                    HStack {
                        pendingLabel.fixedSize()
                        Spacer(minLength: 10)
                        boughtLabel.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        pendingLabel
                        boughtLabel
                    }
                }.font(.subheadline)
                if !store.entries.isEmpty {
                    ProgressView(value: Double(store.boughtCount), total: Double(store.entries.count))
                        .tint(Palette.olive)
                        .accessibilityLabel("Progreso de compra")
                }
                Text(store.usesSharedList ? "Lista pública compartida con la web" : "Guardada en este iPhone")
                    .font(.caption).foregroundStyle(Palette.muted)
                if let message = store.listSyncMessage {
                    Text(message).font(.footnote).foregroundStyle(Palette.muted)
                    Button("Reintentar") { Task { await store.refreshList() } }
                }
                if store.hasPreviousList && store.listIsReady {
                    Button("Incorporar mi lista anterior a la lista pública") {
                        Task { await store.importPreviousList() }
                    }
                    .disabled(store.isMutating)
                }
            }
            .listRowBackground(Palette.ivory).listRowSeparator(.hidden)
            if !store.listIsReady {
                if store.listSyncMessage == nil { ProgressView("Cargando lista compartida…") }
            } else if store.entries.isEmpty {
                ContentUnavailableView {
                    Label("Tu lista está lista para empezar", systemImage: "basket")
                } description: { Text("Añade productos desde el catálogo para tu próximo mercado.") }
                actions: { Button("Ver catálogo", action: browseCatalog).buttonStyle(.bordered) }
                .listRowBackground(Palette.ivory)
            } else if visible.isEmpty {
                ContentUnavailableView.search(text: search).listRowBackground(Palette.ivory)
            } else {
                shoppingSection("Pendientes", entries: visible.filter { !$0.isBought })
                shoppingSection("Comprados", entries: visible.filter(\.isBought))
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden).background(Palette.ivory)
        .foregroundStyle(Palette.night)
        .navigationTitle("Mi lista").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar en mi lista")
        .refreshable { await store.refreshList() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Retirar comprados", systemImage: "checkmark.circle") { store.clearBought() }
                        .disabled(store.boughtCount == 0)
                } label: { Image(systemName: "ellipsis").frame(width: 32, height: 32) }
                .accessibilityLabel("Opciones de mi lista").disabled(store.isMutating)
            }
        }
        .toolbarBackground(Palette.ivory, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }
    private var pendingLabel: some View {
        Text("\(store.pendingCount) pendientes").foregroundStyle(Palette.olive)
    }
    private var boughtLabel: some View {
        Text("\(store.boughtCount) comprados").foregroundStyle(Palette.muted)
    }
    @ViewBuilder private func shoppingSection(_ title: String, entries: [ShoppingEntry]) -> some View {
        if !entries.isEmpty {
            Section(title) {
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 8) {
                        Button { store.toggleBought(id: entry.id) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: entry.isBought ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(Palette.olive).font(.title3)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.name).strikethrough(entry.isBought)
                                        .foregroundStyle(entry.isBought ? Palette.muted : Palette.night)
                                    Text(entry.category).font(.caption).foregroundStyle(Palette.muted)
                                    if let note = entry.note { Text(note).font(.caption).foregroundStyle(Palette.muted) }
                                }
                                Spacer(minLength: 0)
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(entry.name), marcar como \(entry.isBought ? "pendiente" : "comprado")")
                        .accessibilityIdentifier("shopping-\(entry.id)")
                        Stepper(value: Binding(
                            get: { entry.quantity }, set: { store.setQuantity(id: entry.id, quantity: $0) }
                        ), in: 1...99) {
                            Text("Cantidad: \(entry.quantity)").font(.caption).foregroundStyle(Palette.muted)
                        }.accessibilityLabel("Cantidad de \(entry.name)")
                    }
                    .disabled(store.isMutating)
                    .swipeActions {
                        Button("Retirar", role: .destructive) { store.removeFromList(id: entry.id) }
                            .disabled(store.isMutating)
                    }
                }
            }.listRowBackground(Color.white.opacity(0.75))
        }
    }
}
