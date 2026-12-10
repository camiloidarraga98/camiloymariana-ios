import Foundation
import XCTest
@testable import MercadoCore

final class CarullaRemindersTests: XCTestCase {
    func testBogotaWeeklyDatesAndStableIdentifiers() throws {
        let parser = ISO8601DateFormatter()
        let before = try XCTUnwrap(parser.date(from: "2026-12-07T14:00:00Z")) // Monday
        let tuesday = CarullaReminderSchedule(day: .tuesday, time: .morning)
        let wednesday = CarullaReminderSchedule(day: .wednesday, time: .morning)
        XCTAssertEqual(tuesday.components.timeZone?.identifier, "America/Bogota")
        XCTAssertEqual(tuesday.components.weekday, 3)
        XCTAssertEqual(wednesday.components.weekday, 4)
        XCTAssertEqual(tuesday.nextDate(after: before), parser.date(from: "2026-12-08T14:00:00Z"))
        XCTAssertEqual(wednesday.nextDate(after: before), parser.date(from: "2026-12-09T14:00:00Z"))
        let later = try XCTUnwrap(parser.date(from: "2026-12-08T14:00:01Z"))
        XCTAssertEqual(tuesday.nextDate(after: later), parser.date(from: "2026-12-15T14:00:00Z"))
        XCTAssertNotEqual(tuesday.day.notificationID, wednesday.day.notificationID)
        XCTAssertFalse(tuesday.day.notificationBody.contains("%"))
    }

    @MainActor func testDefaultOffAndPermissionOnlyOnEnable() async {
        let storage = TestReminderStorage()
        let schedule = TestReminderScheduler()
        let model = CarullaReminders(storage: storage, scheduler: schedule)
        await model.refresh()
        XCTAssertFalse(model.preferences.tuesday.enabled)
        XCTAssertFalse(model.preferences.wednesday.enabled)
        XCTAssertEqual(schedule.requests, 0)
        XCTAssertTrue(schedule.pending.isEmpty)
        let revised = CarullaReminderTime(hour: 13, minute: 45)!
        await model.setTime(revised, day: .tuesday)
        XCTAssertEqual(schedule.requests, 0)
        XCTAssertTrue(schedule.pending.isEmpty)

        await model.setEnabled(true, day: .tuesday)
        XCTAssertEqual(schedule.requests, 1)
        XCTAssertEqual(schedule.pending, [.init(day: .tuesday, time: revised)])
        await model.setEnabled(true, day: .wednesday)
        XCTAssertEqual(schedule.requests, 1)
        XCTAssertEqual(Set(schedule.pending.map { $0.day.notificationID }).count, 2)
        await model.refresh()
        XCTAssertEqual(Set(schedule.pending.map { $0.day.notificationID }).count, 2)
        await model.setEnabled(false, day: .tuesday)
        XCTAssertEqual(schedule.pending, [.init(day: .wednesday, time: .morning)])
    }

    @MainActor func testDenialAndLaterRevocationDoNotEnableOtherDays() async {
        let storage = TestReminderStorage()
        let scheduler = TestReminderScheduler()
        scheduler.grants = false
        let model = CarullaReminders(storage: storage, scheduler: scheduler)
        await model.setEnabled(true, day: .tuesday)
        XCTAssertEqual(model.authorization, .denied)
        XCTAssertFalse(model.preferences.tuesday.enabled)
        XCTAssertTrue(scheduler.pending.isEmpty)
        scheduler.permission = .allowed
        await model.refresh()
        await model.setEnabled(true, day: .wednesday)
        XCTAssertEqual(scheduler.pending.map(\.day), [.wednesday])
        scheduler.permission = .denied
        await model.refresh()
        XCTAssertEqual(model.authorization, .denied)
        XCTAssertTrue(model.preferences.wednesday.enabled)
        XCTAssertFalse(model.preferences.tuesday.enabled)
        XCTAssertTrue(scheduler.pending.isEmpty)
    }

    @MainActor func testTimesPersistAndSchedulingFailureCanBeRetried() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("reminders.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let storage = FileCarullaReminderPreferencesStorage(url: file)
        let scheduler = TestReminderScheduler()
        scheduler.fail = true
        let model = CarullaReminders(storage: storage, scheduler: scheduler)
        let revised = try XCTUnwrap(CarullaReminderTime(hour: 18, minute: 15))
        await model.setTime(revised, day: .wednesday)
        await model.setEnabled(true, day: .wednesday)
        XCTAssertNotNil(model.error)
        scheduler.fail = false
        let reloaded = CarullaReminders(storage: storage, scheduler: scheduler)
        await reloaded.refresh()
        XCTAssertNil(reloaded.error)
        XCTAssertEqual(scheduler.pending, [.init(day: .wednesday, time: revised)])
        XCTAssertFalse(reloaded.preferences.tuesday.enabled)
    }
}

@MainActor private final class TestReminderStorage: CarullaReminderPreferencesStorage {
    private var preferences = CarullaReminderPreferences()
    func load() throws -> CarullaReminderPreferences { preferences }
    func save(_ value: CarullaReminderPreferences) throws { preferences = value }
}

@MainActor private final class TestReminderScheduler: CarullaReminderScheduling {
    var permission = CarullaReminderAuthorization.notRequested
    var requests = 0
    var grants = true
    var fail = false
    var pending = [CarullaReminderSchedule]()
    func authorization() async -> CarullaReminderAuthorization { permission }
    func requestAuthorization() async throws -> Bool {
        requests += 1
        permission = grants ? .allowed : .denied
        return grants
    }
    func reconcile(_ schedules: [CarullaReminderSchedule]) async throws {
        if fail { throw CocoaError(.fileWriteUnknown) }
        pending = schedules
    }
}
