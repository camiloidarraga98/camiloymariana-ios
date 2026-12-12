import SwiftUI
import MercadoCore

@MainActor struct ShoppingListView: View {
    @Bindable var store: MercadoStore
    let purchases: PurchaseStore
    let browseCatalog: () -> Void
    let showPurchases: () -> Void
    @State private var scan = false
    @State private var importing = false
    @State private var imported = false
    @State private var search = ""
    private enum Filter { case all, pending, bought }
    @State private var filter = Filter.all
    @State private var editingNote: ShoppingEntry?
    @State private var draftNote = ""
    private var sections: [ShoppingSection] {
        let bought: Bool? = filter == .all ? nil : filter == .bought
        return store.catalog.shoppingSections(store.entries, query: search, bought: bought)
    }

    var body: some View {
        let results = sections
        List {
            Section {
                ListProgress(store: store)
                    .listRowInsets(EdgeInsets())
                if !store.entries.isEmpty {
                    Picker("Estado de compra", selection: $filter) {
                        Text("Todos").tag(Filter.all)
                        Text("Pendientes").tag(Filter.pending)
                        Text("Comprados").tag(Filter.bought)
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
                }
                if let message = store.listSyncMessage {
                    Text(message).font(.footnote).foregroundStyle(Palette.muted)
                    Button("Reintentar") { Task { await store.refreshList() } }
                }
                if purchases.storageAvailable && (!store.entries.isEmpty || store.hasPreviousList) {
                    Button { importing = true } label: {
                        Label("Registrar compra", systemImage: "cart.badge.plus")
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }.buttonStyle(.bordered).disabled(store.isMutating)
                    .accessibilityIdentifier("list-import")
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
                VStack(spacing: 14) {
                    MarketArt(key: "list", size: 112)
                    Text("Tu lista está vacía").font(.system(.title2, design: .serif))
                    Button(action: browseCatalog) {
                        Label("Ir al catálogo", systemImage: "square.grid.2x2")
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(MarketActionStyle())
                    .accessibilityIdentifier("list-browse")
                }
                .frame(maxWidth: .infinity).padding(.vertical, 16)
                .listRowBackground(Palette.porcelain)
            } else if results.isEmpty && search.isEmpty {
                ContentUnavailableView {
                    Label(filter == .pending ? "¡Todo comprado!" : "Aún no hay productos comprados", systemImage: "basket")
                } description: { EmptyView() } actions: {
                    Button("Ver todos") { filter = .all }
                }.listRowBackground(Palette.ivory)
            } else if results.isEmpty {
                ContentUnavailableView.search(text: search).listRowBackground(Palette.ivory)
            } else {
                ForEach(results) { group in shoppingSection(group) }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(14)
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
        .sheet(isPresented: $scan) {
            BarcodeSheet(purchases: purchases, market: store, destination: .list)
        }
        .sheet(isPresented: $importing, onDismiss: {
            if imported {
                imported = false
                showPurchases()
            }
        }) {
            PurchaseImportSheet(purchases: purchases, market: store) { imported = true }
        }
        .toolbar {
            ToolbarItem(placement: .principal) { MarketWordmark() }
            ToolbarItem(placement: .topBarLeading) {
                Button(action: browseCatalog) { Image(systemName: "plus") }
                    .accessibilityLabel("Añadir desde el catálogo")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { scan = true } label: { Image(systemName: "barcode.viewfinder") }
                    .accessibilityLabel("Escanear para marcar en Mi lista")
                    .accessibilityIdentifier("list-scan")
                    .disabled(store.isMutating || !store.listIsReady || !purchases.storageAvailable)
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

    private func shoppingSection(_ group: ShoppingSection) -> some View {
        let color = group.key.hasPrefix("1:") ? Palette.terracotta : Palette.olive
        return Section {
            HStack(spacing: 10) {
                MarketArt(key: group.key, size: 42)
                Text(group.category).font(.headline).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text("\(group.items.filter(\.isBought).count)/\(group.items.count)")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(color)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .listRowBackground(color.opacity(0.10))
            .listRowSeparator(.hidden)
            ForEach(group.items) { entry in
                ShoppingRow(entry: entry, store: store, color: color) {
                    editingNote = entry
                    draftNote = entry.note ?? ""
                }
                .disabled(store.isMutating)
                .listRowInsets(EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 4))
                .listRowBackground(Palette.porcelain)
                .swipeActions {
                    Button("Retirar", role: .destructive) { store.removeFromList(id: entry.id) }
                        .disabled(store.isMutating)
                }
            }
        }
    }
}

@MainActor private struct ListProgress: View {
    let store: MercadoStore
    private var percent: Int {
        store.entries.isEmpty ? 0 : 100 * store.boughtCount / store.entries.count
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Mi lista").font(.custom("Georgia", size: 32, relativeTo: .largeTitle))
                        .accessibilityAddTraits(.isHeader)
                    if store.usesSharedList {
                        MarketConnection(store: store, onDark: true)
                    } else {
                        Label("Solo en este iPhone", systemImage: "iphone")
                            .font(.caption).foregroundStyle(Palette.champagne)
                    }
                }
                Spacer(minLength: 0)
                if !store.entries.isEmpty {
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.17), lineWidth: 5)
                        Circle().trim(from: 0, to: CGFloat(store.boughtCount) / CGFloat(store.entries.count))
                            .stroke(Palette.champagne, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("\(percent)%").font(.subheadline.bold().monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.5)
                    }
                    .frame(width: 60, height: 60)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Progreso de compra")
                    .accessibilityValue("\(percent) por ciento")
                }
            }
            if !store.entries.isEmpty {
                Divider().overlay(Color.white.opacity(0.3))
                ViewThatFits(in: .horizontal) {
                    HStack {
                        pendingLabel.fixedSize()
                        Spacer(minLength: 12)
                        boughtLabel.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        pendingLabel
                        boughtLabel
                    }
                }
                .font(.subheadline.weight(.medium).monospacedDigit())
            }
        }
        .foregroundStyle(Palette.porcelain)
        .padding(18)
        .background(Palette.night, in: RoundedRectangle(cornerRadius: 17))
    }

    private var pendingLabel: some View {
        Text(store.pendingCount == 1 ? "1 pendiente" : "\(store.pendingCount) pendientes")
    }
    private var boughtLabel: some View {
        Text(store.boughtCount == 1 ? "1 comprado" : "\(store.boughtCount) comprados")
            .foregroundStyle(Palette.champagne)
    }
}

@MainActor private struct ShoppingRow: View {
    let entry: ShoppingEntry
    let store: MercadoStore
    let color: Color
    let editNote: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                check
                HStack { quantity; Spacer(); options }
            }
        } else {
            HStack(spacing: 4) {
                check
                quantity
                options
            }
        }
    }

    private var check: some View {
        Button { store.toggleBought(id: entry.id) } label: {
            HStack(spacing: 9) {
                Image(systemName: entry.isBought ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(color).font(.title2)
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.name).strikethrough(entry.isBought).font(.body.weight(.medium))
                        .foregroundStyle(entry.isBought ? Palette.muted : Palette.night)
                    if let note = entry.note {
                        Text(note).font(.caption).foregroundStyle(Palette.muted)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(entry.name), marcar como \(entry.isBought ? "pendiente" : "comprado")")
        .accessibilityHint(Text(entry.note ?? ""))
        .accessibilityIdentifier("shopping-\(entry.id)")
    }

    private var quantity: some View {
        HStack(spacing: 0) {
            amountButton(-1)
            Text("\(entry.quantity)").font(.subheadline.weight(.medium).monospacedDigit())
                .frame(minWidth: 22).accessibilityLabel("Cantidad de \(entry.name), \(entry.quantity)")
            amountButton(1)
        }
        .fixedSize()
        .background(Palette.ivory, in: RoundedRectangle(cornerRadius: 12))
    }

    private func amountButton(_ delta: Int) -> some View {
        let next = entry.quantity + delta
        return Button { store.setQuantity(id: entry.id, quantity: next) } label: {
            Image(systemName: delta > 0 ? "plus" : "minus").font(.subheadline)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!(1...99).contains(next))
        .accessibilityLabel("\(delta > 0 ? "Aumentar" : "Disminuir") cantidad de \(entry.name)")
    }

    private var options: some View {
        Menu {
            Button(action: editNote) {
                Label(entry.note == nil ? "Añadir nota" : "Editar nota", systemImage: "square.and.pencil")
            }
            Button("Retirar de mi lista", systemImage: "minus.circle", role: .destructive) {
                store.removeFromList(id: entry.id)
            }
        } label: {
            Image(systemName: "ellipsis").frame(width: 44, height: 44)
        }
        .accessibilityLabel("Opciones de \(entry.name)")
    }
}

@MainActor struct MarketConnection: View {
    let store: MercadoStore
    var onDark = false
    private var status: String {
        if store.listSyncMessage != nil { return "Sin conexión" }
        if !store.listIsReady { return "Conectando…" }
        return store.isLive ? "En vivo" : "Actualización periódica"
    }
    var body: some View {
        Label("Lista pública · \(status)", systemImage: store.isLive ? "dot.radiowaves.left.and.right" : "arrow.triangle.2.circlepath")
            .font(.caption)
            .foregroundStyle(onDark ? Palette.champagne : (store.isLive && store.listSyncMessage == nil ? Palette.olive : Palette.muted))
    }
}
