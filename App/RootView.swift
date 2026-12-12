import SwiftUI
import MercadoCore

enum AppTab: Hashable { case catalog, purchases }

@MainActor struct RootView: View {
    @Bindable var store: MercadoStore
    let isDemo: Bool
    let purchases: PurchaseStore
    let household: HouseholdLink
    let reminders: CarullaReminders
    @State private var tab = AppTab.catalog
    @Environment(\.scenePhase) private var phase
    @ViewBuilder private var catalogView: some View {
        let view = CatalogView(store: store, purchases: purchases, reminders: reminders, link: household, isDemo: isDemo) {
            tab = .purchases
        }
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if isDemo && args.contains("--uitesting") && args.contains("--catalog-compact") {
            view.environment(\.horizontalSizeClass, .compact)
        } else if isDemo && args.contains("--uitesting") && args.contains("--catalog-regular") {
            if args.contains("--catalog-accessibility-text") {
                view.environment(\.horizontalSizeClass, .regular).dynamicTypeSize(.accessibility1)
            } else {
                view.environment(\.horizontalSizeClass, .regular)
            }
        } else {
            view
        }
        #else
        view
        #endif
    }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                catalogView
                    .safeAreaInset(edge: .bottom) { UndoBanner(store: store) }
            }
            .tabItem { Label("Mercado", systemImage: "square.grid.2x2") }
            .tag(AppTab.catalog)
            NavigationStack {
                PurchasesView(purchases: purchases, market: store, reminders: reminders,
                              isDemo: isDemo, householdOrigin: isDemo ? household.origin : LiveCatalogAPI.productionURL)
            }
            .tabItem { Label("Compras", systemImage: "cart") }
            .tag(AppTab.purchases)
        }
        .tint(Palette.night)
        .privacySensitive()
        .task { if !store.hasLoaded { await store.refresh() } }
        .task(id: phase) {
            if phase == .active && !isDemo { await store.followCatalogOnly(settings: purchases.settings) }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            await purchases.followHousehold()
        }
        .task(id: phase) {
            if phase == .active && !isDemo { await MarketNotifications.shared.resume() }
        }
        .task { await reminders.refresh() }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .active {
                Task { await store.refresh() }
                Task { await reminders.refresh() }
            }
        }
        .alert("No pudimos completar la acción", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("Entendido") { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
    }
}

@MainActor struct UndoBanner: View {
    @Bindable var store: MercadoStore
    var body: some View {
        if let notice = store.notice {
            HStack(spacing: 8) {
                Text(notice).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("notice")
                Spacer(minLength: 0)
                if store.canUndo {
                    Button("Deshacer") { Task { await store.undo() } }
                        .font(.footnote.bold())
                        .disabled(store.isMutating || store.isLoading)
                        .accessibilityIdentifier("undo")
                        .frame(minHeight: 44)
                }
                Button { store.dismissNotice() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Cerrar aviso")
                .disabled(store.isMutating)
            }
            .foregroundStyle(.white)
            .tint(.white)
            .padding(.leading, 16)
            .background(Palette.night, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .accessibilityElement(children: .contain)
        }
    }
}
