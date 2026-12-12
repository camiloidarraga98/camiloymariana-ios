import SwiftUI
import MercadoCore

@MainActor struct MarketSettingsLink: View {
    let purchases: PurchaseStore
    let reminders: CarullaReminders
    let isDemo: Bool

    var body: some View {
        NavigationLink {
            MarketSettingsView(purchases: purchases, reminders: reminders, isDemo: isDemo)
        } label: { Image(systemName: "gearshape") }
        .accessibilityLabel("Configuración")
        .accessibilityIdentifier("market-settings")
    }
}

@MainActor private struct MarketSettingsView: View {
    let purchases: PurchaseStore
    let reminders: CarullaReminders
    let isDemo: Bool

    var body: some View {
        List {
            if !isDemo {
                Section {
                    NavigationLink {
                        NotificationSettingsView()
                    } label: { Label("Avisos de Mercado", systemImage: "bell") }
                    NavigationLink {
                        StoreEditor(settings: purchases.settings)
                    } label: { Label("Tiendas", systemImage: "storefront") }
                    NavigationLink {
                        HistoryEditor(purchases: purchases)
                    } label: { Label("Historial de compras", systemImage: "cart") }
                } footer: {
                    Text("Todos pueden editar las tiendas y el historial. Los cambios se sincronizan con la web.")
                }
            }
            Section {
                NavigationLink {
                    CarullaRemindersView(reminders: reminders)
                } label: { Label("Avisos de Carulla", systemImage: "calendar") }
                .accessibilityIdentifier("carulla-reminders")
            } header: { Text("Recordatorios de este iPhone") }
        }
        .navigationTitle("Configuración").navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden).background(Palette.ivory)
        .task { if !isDemo { await purchases.settings.refresh() } }
    }
}

@MainActor private struct SettingsStatus: View {
    let settings: MarketSettings
    var body: some View {
        if settings.offline || settings.error != nil {
            Section {
                Text(settings.error ?? "Sin conexión. Vuelve a consultar los datos compartidos.")
                    .foregroundStyle(Palette.terracotta)
                Button("Actualizar") {
                    settings.error = nil
                    Task { await settings.refresh() }
                }
            }
        } else if !settings.ready {
            ProgressView(settings.saving ? "Guardando…" : "Consultando…")
        }
    }
}

@MainActor private struct StoreEditor: View {
    let settings: MarketSettings
    @State private var name = ""
    @State private var editing: String?
    @State private var removing: String?
    @State private var version = -1
    @FocusState private var focused: Bool

    private func reset() {
        name = ""
        editing = nil
        focused = false
    }

    private func save() {
        var next = settings.stores
        let revision = editing == nil ? settings.revision : version
        let entered = name
        if let editing {
            guard let index = next.firstIndex(of: editing), revision == settings.revision else {
                reset()
                settings.error = "Las tiendas cambiaron. Elige de nuevo la que quieres editar."
                return
            }
            next[index] = entered
        } else { next.append(entered) }
        Task {
            if await settings.saveStores(next, replacing: revision) { reset() }
        }
    }

    var body: some View {
        List {
            SettingsStatus(settings: settings)
            Section {
                TextField("Nombre de la tienda", text: $name)
                    .focused($focused)
                    .textInputAutocapitalization(.words)
                    .onSubmit { if settings.ready { save() } }
                Button(editing == nil ? "Añadir tienda" : "Guardar nombre") { save() }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if editing != nil { Button("Cancelar edición") { reset() } }
            } footer: { Text("El carrito y las compras anteriores conservan su tienda original.") }
            .disabled(!settings.ready)
            Section("Nueva compra") {
                ForEach(settings.stores, id: \.self) { store in
                    HStack {
                        Text(store)
                        Spacer()
                        Menu {
                            Button("Editar") {
                                version = settings.revision
                                editing = store
                                name = store
                                focused = true
                            }
                            Button("Quitar", role: .destructive) {
                                version = settings.revision
                                removing = store
                            }
                        } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }
                        .accessibilityLabel("Opciones de \(store)")
                    }
                }
                Text("Otra tienda").foregroundStyle(Palette.muted)
            }.disabled(!settings.ready || editing != nil)
        }
        .navigationTitle("Tiendas").navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden).background(Palette.ivory)
        .refreshable { await settings.refresh() }
        .alert("¿Quitar \(removing ?? "") para todos?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { store in
            Button("Quitar", role: .destructive) {
                let revision = version
                let next = settings.stores.filter { $0 != store }
                Task { await settings.saveStores(next, replacing: revision) }
            }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in Text("Dejará de aparecer en Nueva compra.") }
    }
}

@MainActor private struct HistoryEditor: View {
    let purchases: PurchaseStore
    private var settings: MarketSettings { purchases.settings }
    @State private var showingTrash = false
    @State private var removing: CompletedPurchase?
    @State private var version = -1

    private var rows: [CompletedPurchase] {
        purchases.ledger.history.filter { settings.trash.contains($0.id) == showingTrash }
    }

    var body: some View {
        List {
            SettingsStatus(settings: settings)
            Section {
                Picker("Compras", selection: $showingTrash) {
                    Text("Historial").tag(false)
                    Text("Papelera").tag(true)
                }.pickerStyle(.segmented)
            } footer: {
                Text("Las compras borradas salen del historial y las estadísticas de todos. Puedes recuperarlas sin modificar «En casa» ni el carrito.")
            }
            Section {
                if rows.isEmpty { Text(showingTrash ? "La papelera está vacía." : "Sin compras guardadas.") }
                ForEach(rows) { purchase in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(purchase.store).font(.headline)
                        Text(purchase.finishedAt.formatted(date: .abbreviated, time: .shortened))
                        Text(purchase.lines.count == 1 ? "1 producto" : "\(purchase.lines.count) productos").font(.footnote).foregroundStyle(Palette.muted)
                        if let receipt = purchase.receipt {
                            Text(receipt.amount.formatted(.currency(code: receipt.currency.rawValue)))
                                .font(.subheadline).foregroundStyle(Palette.olive)
                        }
                        if showingTrash {
                            Button("Recuperar") {
                                let revision = settings.revision
                                Task { await settings.move(purchase.id, toTrash: false, replacing: revision) }
                            }
                        } else {
                            Button("Borrar", role: .destructive) {
                                version = settings.revision
                                removing = purchase
                            }
                        }
                    }.buttonStyle(.borderless)
                }
            }.disabled(!settings.ready || !purchases.homeReady)
        }
        .navigationTitle("Historial de compras").navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden).background(Palette.ivory)
        .refreshable { await purchases.refresh(); await settings.refresh() }
        .alert("¿Mover a la papelera compartida?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { purchase in
            Button("Borrar", role: .destructive) {
                let revision = version
                Task { await settings.move(purchase.id, toTrash: true, replacing: revision) }
            }
            Button("Cancelar", role: .cancel) {}
        } message: { purchase in
            Text("\(purchase.store) · \(purchase.finishedAt.formatted(date: .abbreviated, time: .shortened))")
        }
    }
}
