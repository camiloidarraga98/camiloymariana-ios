import Foundation
import Observation

public enum CarullaReminderDay: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case tuesday, wednesday
    public var id: String { rawValue }
    public var notificationID: String { "co.camiloymariana.carulla.\(rawValue)" }
    public var weekday: Int { self == .tuesday ? 3 : 4 }
    public var day: String { self == .tuesday ? "Martes" : "Miércoles" }
    public var category: String { self == .tuesday ? "Frutas y verduras" : "Carnes" }
    public var notificationTitle: String { "Carulla · \(category)" }
    public var notificationBody: String { "Revisa las ofertas disponibles hoy en Carulla." }
}

public struct CarullaReminderTime: Codable, Equatable, Sendable {
    public let hour: Int
    public let minute: Int
    public init?(hour: Int, minute: Int) {
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        self.hour = hour; self.minute = minute
    }
    private init(defaultHour: Int) { hour = defaultHour; minute = 0 }
    public static let morning = CarullaReminderTime(defaultHour: 9)
    public var isValid: Bool { (0..<24).contains(hour) && (0..<60).contains(minute) }
}

public struct CarullaReminderSettings: Codable, Equatable, Sendable {
    public var enabled = false
    public var time = CarullaReminderTime.morning
    public init() {}
}

public struct CarullaReminderPreferences: Codable, Equatable, Sendable {
    public var tuesday = CarullaReminderSettings()
    public var wednesday = CarullaReminderSettings()
    public init() {}
    public subscript(day: CarullaReminderDay) -> CarullaReminderSettings {
        get { day == .tuesday ? tuesday : wednesday }
        set { if day == .tuesday { tuesday = newValue } else { wednesday = newValue } }
    }
}

public struct CarullaReminderSchedule: Equatable, Sendable {
    public let day: CarullaReminderDay
    public let time: CarullaReminderTime
    public init(day: CarullaReminderDay, time: CarullaReminderTime) { self.day = day; self.time = time }

    public static var colombiaTimeZone: TimeZone {
        TimeZone(identifier: "America/Bogota") ?? TimeZone(secondsFromGMT: -5 * 3600) ?? .gmt
    }
    public static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = colombiaTimeZone
        return value
    }
    public var components: DateComponents {
        DateComponents(calendar: Self.calendar, timeZone: Self.colombiaTimeZone, hour: time.hour, minute: time.minute, second: 0, weekday: day.weekday)
    }
    public func nextDate(after date: Date) -> Date? {
        Self.calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime)
    }
}

public enum CarullaReminderAuthorization: Equatable, Sendable { case unknown, notRequested, denied, allowed }

@MainActor public protocol CarullaReminderScheduling {
    func authorization() async -> CarullaReminderAuthorization
    func requestAuthorization() async throws -> Bool
    func reconcile(_ schedules: [CarullaReminderSchedule]) async throws
}

@MainActor public protocol CarullaReminderPreferencesStorage {
    func load() throws -> CarullaReminderPreferences
    func save(_ preferences: CarullaReminderPreferences) throws
}

private enum ReminderPreferencesError: Error { case invalidTime }
@MainActor public final class FileCarullaReminderPreferencesStorage: CarullaReminderPreferencesStorage {
    public let url: URL
    public init(url: URL) { self.url = url }
    public func load() throws -> CarullaReminderPreferences {
        guard FileManager.default.fileExists(atPath: url.path) else { return CarullaReminderPreferences() }
        let preferences = try JSONDecoder().decode(CarullaReminderPreferences.self, from: Data(contentsOf: url))
        guard CarullaReminderDay.allCases.allSatisfy({ preferences[$0].time.isValid }) else {
            throw ReminderPreferencesError.invalidTime
        }
        return preferences
    }
    public func save(_ preferences: CarullaReminderPreferences) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(preferences).write(to: url, options: .atomic)
    }
}

@MainActor @Observable public final class CarullaReminders {
    public private(set) var preferences = CarullaReminderPreferences()
    public private(set) var authorization = CarullaReminderAuthorization.unknown
    public private(set) var busy = false
    public private(set) var storageAvailable = false
    public private(set) var error: String?
    @ObservationIgnored private let storage: any CarullaReminderPreferencesStorage
    @ObservationIgnored private let scheduler: any CarullaReminderScheduling

    public init(storage: any CarullaReminderPreferencesStorage, scheduler: any CarullaReminderScheduling) {
        self.storage = storage; self.scheduler = scheduler
        load()
    }
    private func load() {
        do { preferences = try storage.load(); storageAvailable = true; error = nil }
        catch { storageAvailable = false; self.error = "No pudimos leer los ajustes guardados." }
    }

    public func refresh() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        if !storageAvailable { load() }
        authorization = await scheduler.authorization()
        if storageAvailable {
            await reconcile()
        } else {
            // If saved preferences are unreadable, do not leave unverifiable alerts enabled.
            try? await scheduler.reconcile([])
        }
    }
    public func setEnabled(_ enabled: Bool, day: CarullaReminderDay) async {
        guard storageAvailable, !busy, preferences[day].enabled != enabled else { return }
        busy = true; defer { busy = false }
        error = nil
        if enabled {
            authorization = await scheduler.authorization()
            if authorization == .notRequested {
                do {
                    let granted = try await scheduler.requestAuthorization()
                    authorization = granted ? .allowed : await scheduler.authorization()
                } catch {
                    self.error = "No pudimos pedir permiso para los avisos."
                    return
                }
            }
            guard authorization == .allowed else { return }
        }
        var next = preferences; next[day].enabled = enabled
        if save(next) { await reconcile() }
    }
    public func setTime(_ time: CarullaReminderTime, day: CarullaReminderDay) async {
        guard storageAvailable, !busy, time.isValid, preferences[day].time != time else { return }
        busy = true; defer { busy = false }
        var next = preferences; next[day].time = time
        if save(next) { await reconcile() }
    }
    private func save(_ next: CarullaReminderPreferences) -> Bool {
        do { try storage.save(next); preferences = next; error = nil; return true }
        catch { self.error = "No pudimos guardar los cambios. Tus ajustes no se modificaron."; return false }
    }
    private func reconcile() async {
        let schedules = authorization == .allowed ? CarullaReminderDay.allCases.compactMap { day -> CarullaReminderSchedule? in
            let preference = preferences[day]
            return preference.enabled ? CarullaReminderSchedule(day: day, time: preference.time) : nil
        } : []
        do { try await scheduler.reconcile(schedules); error = nil }
        catch { self.error = "Los ajustes están guardados, pero iOS no confirmó una actualización de los avisos. Intenta de nuevo." }
    }
}
