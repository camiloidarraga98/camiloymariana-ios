import SwiftUI
import UIKit
import UserNotifications
import MercadoCore

@MainActor @Observable final class MarketNotifications {
    static let shared = MarketNotifications()
    private struct Preferences: Codable {
        var key = PushRegistration.installationKey()
        var enabled = false
        var pendingRemoval = false
    }
    private let queue = RegistrationQueue()
    private var preferences = Preferences()
    private var generation = 0
    private var active = false
    private var loaded = false
    private let folder = URL.applicationSupportDirectory.appending(path: "MarketNotifications", directoryHint: .isDirectory)
    private var file: URL { folder.appending(path: "subscription.json") }
    var enabled: Bool { active && preferences.enabled }
    private(set) var denied = false
    private(set) var status = ""
    private(set) var retry = false
    private(set) var requesting = false

    private func load() -> Bool {
        if loaded { return true }
        do {
            if FileManager.default.fileExists(atPath: file.path) {
                preferences = try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: file))
            }
            loaded = true
            return true
        } catch {
            status = "No se pudieron consultar las preferencias. Desbloquea el teléfono y vuelve a intentarlo."
            retry = true
            return false
        }
    }

    private func persist(_ value: Preferences) -> Bool {
        do {
            var directory = folder
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try directory.setResourceValues(flags)
            try JSONEncoder().encode(value).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            preferences = value
            return true
        } catch {
            status = "No se pudo guardar la preferencia en este iPhone."
            retry = true
            return false
        }
    }

    // Only called from the active, signed app. Carulla consent never implies
    // permission to enroll in public broadcasts.
    func resume() async {
        #if DEBUG || targetEnvironment(simulator)
        return
        #else
        active = true
        guard !requesting, load() else { return }
        let expected = generation
        let auth = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        guard expected == generation, !requesting else { return }
        denied = auth == .denied
        if preferences.enabled {
            if auth == .authorized || auth == .provisional || auth == .ephemeral { register() }
            else { await disable() }
        } else if preferences.pendingRemoval { await disable() }
        #endif
    }

    func toggle(_ on: Bool) async {
        guard active, !requesting, load() else { return }
        guard on else { await disable(); return }
        requesting = true
        defer { requesting = false }
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            denied = !granted
            guard granted else { status = "Para recibir avisos, concede permiso en Ajustes."; return }
            var next = preferences
            next.enabled = true
            next.pendingRemoval = false
            guard persist(next) else { return }
            register()
        } catch {
            status = "No se pudo consultar el permiso de notificaciones."
        }
    }

    private func register() {
        generation += 1
        status = "Conectando con Apple…"
        retry = false
        UIApplication.shared.registerForRemoteNotifications()
    }

    func registered(_ token: Data) async {
        guard enabled else { return }
        generation += 1
        let expected = generation
        let ok = await queue.update(key: preferences.key, token: token)
        guard generation == expected, enabled else { return }
        status = ok ? "Este iPhone está suscrito." : "Registro pendiente. Se volverá a intentar al abrir la app."
        retry = !ok
    }

    func failed() {
        guard enabled else { return }
        retry = true
        status = "No se pudo conectar con Apple. Vuelve a intentarlo."
    }

    private func disable() async {
        var next = preferences
        next.enabled = false
        next.pendingRemoval = true
        guard persist(next) else { return }
        generation += 1
        let expected = generation
        UIApplication.shared.unregisterForRemoteNotifications()
        status = "Desactivando avisos…"
        let ok = await queue.update(key: next.key, token: nil)
        guard generation == expected, !enabled else { return }
        retry = !ok
        if ok {
            next.pendingRemoval = false
            if persist(next) { status = "Avisos desactivados en este iPhone." }
        } else {
            status = "Desactivados en este iPhone. Falta confirmar la baja en el servidor."
        }
    }
}

@MainActor struct NotificationSettingsView: View {
    private let notices = MarketNotifications.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section {
                Text("Cualquier visitante puede enviar un aviso a todos los iPhone suscritos. El mensaje puede aparecer en la pantalla bloqueada.")
                    .font(.subheadline)
                #if DEBUG || targetEnvironment(simulator)
                Text("La recepción requiere la versión de TestFlight en un iPhone.").foregroundStyle(Palette.muted)
                #else
                Toggle("Recibir avisos de Mercado", isOn: Binding(
                    get: { notices.enabled },
                    set: { on in Task { await notices.toggle(on) } }
                )).disabled(notices.requesting).tint(Palette.olive)
                if !notices.status.isEmpty { Text(notices.status).font(.footnote) }
                if notices.retry { Button("Reintentar") { Task { await notices.resume() } } }
                if notices.denied, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    Button("Abrir ajustes de notificaciones") { openURL(url) }
                }
                #endif
            } header: { Text("En este iPhone") }
            Section {
                Link(destination: URL(string: "https://camiloymariana.co/#avisos")!) {
                    Label("Crear aviso para todos", systemImage: "square.and.pencil")
                }
            } footer: { Text("El panel web permite revisar el mensaje antes de enviarlo.") }
        }
        .navigationTitle("Avisos de Mercado")
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden).background(Palette.ivory)
    }
}
