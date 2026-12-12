import SwiftUI
import UIKit
import UserNotifications
import MercadoCore

@MainActor final class SystemCarullaScheduler: CarullaReminderScheduling {
    private let center = UNUserNotificationCenter.current()

    func authorization() async -> CarullaReminderAuthorization {
        switch (await center.notificationSettings()).authorizationStatus {
        case .notDetermined: return .notRequested
        case .denied: return .denied
        case .authorized, .provisional, .ephemeral: return .allowed
        @unknown default: return .unknown
        }
    }

    func requestAuthorization() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound])
    }

    func reconcile(_ schedules: [CarullaReminderSchedule]) async throws {
        let current = await center.pendingNotificationRequests()
        let desired = Set(schedules.map { $0.day.notificationID })
        let disabled = CarullaReminderDay.allCases.map(\.notificationID).filter { !desired.contains($0) }
        center.removePendingNotificationRequests(withIdentifiers: disabled)
        for schedule in schedules {
            let identifier = schedule.day.notificationID
            if let request = current.first(where: { $0.identifier == identifier }),
               let trigger = request.trigger as? UNCalendarNotificationTrigger,
               trigger.repeats,
               trigger.dateComponents.weekday == schedule.day.weekday,
               trigger.dateComponents.hour == schedule.time.hour,
               trigger.dateComponents.minute == schedule.time.minute,
               trigger.dateComponents.second == 0,
               trigger.dateComponents.timeZone == CarullaReminderSchedule.colombiaTimeZone,
               request.content.title == schedule.day.notificationTitle,
               request.content.body == schedule.day.notificationBody { continue }

            let content = UNMutableNotificationContent()
            content.title = schedule.day.notificationTitle
            content.body = schedule.day.notificationBody
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: schedule.components, repeats: true)
            try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        }
    }
}

@MainActor final class DemoCarullaScheduler: CarullaReminderScheduling {
    private var permission: CarullaReminderAuthorization = .notRequested
    func authorization() async -> CarullaReminderAuthorization { permission }
    func requestAuthorization() async throws -> Bool { permission = .allowed; return true }
    func reconcile(_ schedules: [CarullaReminderSchedule]) async throws {}
}

final class CarullaAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Task { @MainActor in await MarketNotifications.shared.registered(token) }
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in MarketNotifications.shared.failed() }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        if notification.request.trigger is UNPushNotificationTrigger,
           notification.request.content.userInfo["marketNotice"] as? Bool == true {
            let subscribed = await MainActor.run { MarketNotifications.shared.enabled }
            return subscribed ? [.banner, .list, .sound] : []
        }
        guard CarullaReminderDay.allCases.contains(where: { $0.notificationID == notification.request.identifier }) else { return [] }
        return [.banner, .list, .sound]
    }
}

@MainActor struct CarullaRemindersView: View {
    @Bindable var reminders: CarullaReminders
    @Environment(\.openURL) private var openURL
    @State private var editing: CarullaReminderDay?

    var body: some View {
        List {
            Section {
                BrandHeader(title: "Avisos", subtitle: "de Carulla")
                    .listRowInsets(EdgeInsets())
                Text("Tú eliges si quieres un aviso para revisar las ofertas. No confirma descuentos vigentes.")
                    .font(.subheadline).foregroundStyle(Palette.muted)
            }.listRowBackground(Palette.ivory).listRowSeparator(.hidden)

            if reminders.authorization == .denied {
                Section {
                    Text("Los avisos están desactivados en los ajustes del iPhone.")
                        .font(.subheadline)
                    Button("Abrir ajustes de notificaciones") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                }.listRowBackground(Color.white.opacity(0.75))
            }

            ForEach(CarullaReminderDay.allCases) { day in
                Section {
                    let enabled = reminders.preferences[day].enabled
                    Button {
                        Task { await reminders.setEnabled(!enabled, day: day) }
                    } label: {
                        HStack(spacing: 12) {
                            Text(day.category).foregroundStyle(Palette.night)
                            Spacer(minLength: 8)
                            Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(enabled ? Palette.olive : Palette.muted)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(day.category)
                    .accessibilityValue(enabled ? "Activado" : "Desactivado")
                    .accessibilityHint(enabled ? "Desactiva este aviso" : "Activa este aviso")
                    .accessibilityIdentifier("carulla-toggle-\(day.id)")
                    .disabled(reminders.busy || !reminders.storageAvailable)
                    Button { editing = day } label: {
                        LabeledContent("Hora en Colombia") {
                            Text(timeText(reminders.preferences[day].time))
                                .foregroundStyle(Palette.olive)
                        }
                    }
                    .accessibilityIdentifier("carulla-time-\(day.id)")
                    .disabled(reminders.busy || !reminders.storageAvailable)
                } header: { Text(day.day).foregroundStyle(Palette.olive) }
                  .listRowBackground(Color.white.opacity(0.75))
            }

            if let warning = reminders.error {
                Section {
                    Text(warning).foregroundStyle(Palette.terracotta)
                    Button("Reintentar") { Task { await reminders.refresh() } }.disabled(reminders.busy)
                }.listRowBackground(Color.white.opacity(0.75))
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden).background(Palette.ivory)
        .foregroundStyle(Palette.night)
        .navigationTitle("Avisos de Carulla").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { day in
            ReminderTimeSheet(day: day, time: reminders.preferences[day].time) { time in
                Task { await reminders.setTime(time, day: day) }
            }
        }
    }

    private func timeText(_ time: CarullaReminderTime) -> String {
        let hour = time.hour % 12 == 0 ? 12 : time.hour % 12
        let minutes = String(format: "%02d", time.minute)
        return "\(hour):\(minutes) \(time.hour < 12 ? "a. m." : "p. m.")"
    }
}

private struct ReminderTimeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let day: CarullaReminderDay
    let save: (CarullaReminderTime) -> Void
    @State private var date: Date

    init(day: CarullaReminderDay, time: CarullaReminderTime, save: @escaping (CarullaReminderTime) -> Void) {
        self.day = day; self.save = save
        let calendar = CarullaReminderSchedule.calendar
        _date = State(initialValue: calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: .now) ?? .now)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Hora", selection: $date, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel)
                        .environment(\.timeZone, CarullaReminderSchedule.colombiaTimeZone)
                        .environment(\.calendar, CarullaReminderSchedule.calendar)
                } footer: { Text("Hora de Colombia (Bogotá).") }
            }
            .scrollContentBackground(.hidden).background(Palette.ivory)
            .navigationTitle(day.day).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        let components = CarullaReminderSchedule.calendar.dateComponents([.hour, .minute], from: date)
                        if let hour = components.hour, let minute = components.minute,
                           let time = CarullaReminderTime(hour: hour, minute: minute) { save(time) }
                        dismiss()
                    }.accessibilityIdentifier("carulla-time-save")
                }
            }
        }.tint(Palette.night)
    }
}
