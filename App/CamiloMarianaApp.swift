import SwiftUI
import MercadoCore

@main @MainActor struct CamiloMarianaApp: App {
    @State private var store: MercadoStore
    private let isDemo: Bool
    @State private var purchases: PurchaseStore
    @State private var reminders: CarullaReminders
    @UIApplicationDelegateAdaptor(CarullaAppDelegate.self) private var notificationDelegate
    init() {
        let arguments = ProcessInfo.processInfo.arguments
        let demo = arguments.contains("--demo")
        var localURL: URL?
        #if DEBUG
        if let index = arguments.firstIndex(of: "--local-api"), arguments.indices.contains(index + 1),
           let url = URL(string: arguments[index + 1]), url.scheme == "http",
           url.host == "localhost", url.user == nil, url.password == nil {
            localURL = url
        }
        #endif
        isDemo = demo || localURL != nil
        let api: any CatalogAPI = demo
            ? DemoCatalogAPI(catalog: (try? Catalog.demo()) ?? .empty)
            : LiveCatalogAPI(baseURL: localURL ?? LiveCatalogAPI.productionURL)
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CamiloMariana", isDirectory: true)
        let filename = demo ? "shopping-demo.json" : (localURL != nil ? "shopping-local.json" : "shopping.json")
        let url = directory.appendingPathComponent(filename)
        if demo && ProcessInfo.processInfo.arguments.contains("--uitesting") {
            try? FileManager.default.removeItem(at: url)
        }
        let purchaseFilename = demo ? "purchases-demo.json" : (localURL != nil ? "purchases-local.json" : "purchases.json")
        let purchaseURL = directory.appendingPathComponent(purchaseFilename)
        if demo && ProcessInfo.processInfo.arguments.contains("--uitesting") {
            try? FileManager.default.removeItem(at: purchaseURL)
        }
        let reminderFilename = demo ? "carulla-reminders-demo.json" : (localURL != nil ? "carulla-reminders-local.json" : "carulla-reminders.json")
        let reminderURL = directory.appendingPathComponent(reminderFilename)
        if demo && ProcessInfo.processInfo.arguments.contains("--uitesting") {
            try? FileManager.default.removeItem(at: reminderURL)
        }
        let scheduler: any CarullaReminderScheduling = (demo || localURL != nil) ? DemoCarullaScheduler() : SystemCarullaScheduler()
        _reminders = State(initialValue: CarullaReminders(storage: FileCarullaReminderPreferencesStorage(url: reminderURL), scheduler: scheduler))
        let purchases = PurchaseStore(storage: FilePurchaseLedgerStorage(url: purchaseURL),
                                      remote: api as? any PurchaseSyncAPI)
        _purchases = State(initialValue: purchases)
        _store = State(initialValue: MercadoStore(api: api, storage: FileListStorage(url: url),
                                                  sharedList: api as? any ShoppingListAPI, purchases: purchases))
    }
    var body: some Scene {
        WindowGroup {
            RootView(store: store, isDemo: isDemo, purchases: purchases, reminders: reminders)
                .preferredColorScheme(.light)
        }
    }
}
