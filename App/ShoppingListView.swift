import SwiftUI
import MercadoCore

@MainActor struct ShoppingListView: View {
    @Bindable var store: MercadoStore
    let browseCatalog: () -> Void
    @State private var search = ""
    private enum Filter { case all, pending, bought }
    @State private var filter = Filter.all
    @State private var editingNote: ShoppingEntry?
    @State private var draftNote = ""
    private var visible: [ShoppingEntry] {
        let term = search.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es_CO"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let order = Dictionary(uniqueKeysWithValues: store.catalog.products.enumerated().map { ($0.element.id, $0.offset) })
        return store.entries.filter {
            if filter == .pending && $0.isBought { return false }
            if filter == .bought && !$0.isBought { return false }
            return term.isEmpty || ($0.name + " " + $0.category + " " + ($0.note ?? ""))
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es_CO"))
                .contains(term)
        }.sorted { (order[$0.id] ?? .max) < (order[$1.id] ?? .max) }
    }
    var body: some View {
        let results = visible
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
                if store.usesSharedList {
                    MarketConnection(store: store)
                } else {
                    Text("Guardada en este iPhone").font(.caption).foregroundStyle(Palette.muted)
                }
                if !store.entries.isEmpty {
                    Picker("Estado de compra", selection: $filter) {
                        Text("Todos").tag(Filter.all)
                        Text("Pendientes").tag(Filter.pending)
                        Text("Comprados").tag(Filter.bought)
                    }.pickerStyle(.segmented)
                }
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
            } else if results.isEmpty && search.isEmpty {
                ContentUnavailableView {
                    Label(filter == .pending ? "¡Todo comprado!" : "Aún no hay productos comprados", systemImage: "basket")
                } description: { EmptyView() } actions: {
                    Button("Ver todos") { filter = .all }
                }.listRowBackground(Palette.ivory)
            } else if results.isEmpty {
                ContentUnavailableView.search(text: search).listRowBackground(Palette.ivory)
            } else {
                shoppingSection("Pendientes", entries: results.filter { !$0.isBought })
                shoppingSection("Comprados", entries: results.filter(\.isBought))
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden).background(Palette.ivory)
        .foregroundStyle(Palette.night)
        .navigationTitle("Mi lista").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar en mi lista")
        .refreshable { await store.refreshList() }
        .onChange(of: store.entries.isEmpty) { _, empty in
            if empty { filter = .all }
        }
        .alert("Nota para esta compra", isPresented: Binding(
            get: { editingNote != nil },
            set: { if !$0 { editingNote = nil } }
        ), presenting: editingNote) { item in
            TextField("Ej. Dos maduros y uno verde", text: $draftNote)
            Button("Cancelar", role: .cancel) {}
            Button("Guardar") { store.setNote(for: item, note: draftNote) }
                .disabled(store.isMutating)
        } message: { item in
            Text(store.usesSharedList ? "\(item.name) · Visible en la lista pública" : item.name)
        }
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
                        HStack {
                            Button {
                                editingNote = entry
                                draftNote = entry.note ?? ""
                            } label: {
                                Image(systemName: "square.and.pencil").frame(width: 44, height: 44)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Nota de \(entry.name)")
                            Stepper(value: Binding(
                                get: { entry.quantity }, set: { store.setQuantity(id: entry.id, quantity: $0) }
                            ), in: 1...99) {
                                Text("Cantidad: \(entry.quantity)").font(.caption).foregroundStyle(Palette.muted)
                            }.accessibilityLabel("Cantidad de \(entry.name)")
                        }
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

@MainActor struct MarketConnection: View {
    let store: MercadoStore
    private var status: String {
        if store.listSyncMessage != nil { return "Sin conexión" }
        if !store.listIsReady { return "Conectando…" }
        return store.isLive ? "En vivo" : "Actualización periódica"
    }
    var body: some View {
        Label("Lista pública · \(status)", systemImage: store.isLive ? "dot.radiowaves.left.and.right" : "arrow.triangle.2.circlepath")
            .font(.caption)
            .foregroundStyle(store.isLive && store.listSyncMessage == nil ? Palette.olive : Palette.muted)
    }
}
