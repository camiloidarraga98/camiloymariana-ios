import Foundation
import XCTest
@testable import MercadoCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private actor SettingsServer: HTTPTransport {
    let id = UUID()
    private var revision = 0
    private var stores = ["Carulla", "Éxito"]
    private var deleted = false
    private var posts = 0

    func count() -> Int { posts }

    func data(for request: URLRequest) throws -> (Data, HTTPURLResponse) {
        XCTAssertEqual(request.url?.absoluteString, "https://camiloymariana.co/api/configuracion")
        var code = 200
        if request.httpMethod == "POST" {
            posts += 1
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            if object["revision"] as? Int != revision {
                code = 409
            } else {
                switch object["kind"] as? String {
                case "stores":
                    stores = try XCTUnwrap(object["stores"] as? [String])
                case "restore", "trash":
                    XCTAssertEqual(object["id"] as? String, id.uuidString)
                    XCTAssertEqual(object["confirmed"] as? Bool, true)
                    deleted = (object["kind"] as? String) == "trash"
                default: XCTFail("Unknown command")
                }
                revision += 1
            }
        }
        let state: [String: Any] = ["revision": revision, "stores": stores,
                                    "trash": deleted ? [id.uuidString.lowercased()] : []]
        return (try JSONSerialization.data(withJSONObject: state),
                HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil,
                                headerFields: ["Content-Type": "application/json"])!)
    }
}

private actor RecordedEnrolments {
    private var commands = [Bool]()
    private(set) var started = false
    func record(_ token: Data?) async throws {
        started = true
        if token != nil { try await Task.sleep(for: .milliseconds(30)) }
        commands.append(token != nil)
    }
    func states() -> [Bool] { commands }
}

final class MarketSettingsTests: XCTestCase {
    @MainActor func testStoresAndTrashSharedAcrossClientsAndConflicts() async {
        let server = SettingsServer()
        let phone = MarketSettings(transport: server)
        let web = MarketSettings(transport: server)
        await phone.refresh()
        await web.refresh()
        XCTAssertEqual(phone.stores, ["Carulla", "Éxito"])
        await phone.saveStores(["  Mercado   local  ", "Éxito"], replacing: 0)
        await web.saveStores(["Cambio simultáneo"], replacing: 0)
        XCTAssertNotNil(web.error)
        XCTAssertEqual(web.stores, ["Mercado local", "Éxito"])
        await web.move(server.id, toTrash: true, replacing: 1)
        await phone.refresh()
        XCTAssertEqual(phone.trash, [server.id])
        await phone.move(server.id, toTrash: false, replacing: 2)
        await web.refresh()
        XCTAssertTrue(web.trash.isEmpty)
        XCTAssertEqual(web.stores, phone.stores)
        XCTAssertEqual(web.revision, 3)
    }

    @MainActor func testRejectsInvalidNamesAndStaleEditsBeforeSending() async {
        let server = SettingsServer()
        let model = MarketSettings(transport: server)
        await model.refresh()
        for names in [["Otra tienda"], ["Éxito","exito"], [" "], [String(repeating:"y",count:61)]] {
            let result = await model.saveStores(names, replacing: 0)
            XCTAssertFalse(result)
        }
        await model.move(server.id, toTrash: true, replacing: 2)
        let count = await server.count()
        XCTAssertEqual(count, 0)
        XCTAssertEqual(model.revision, 0)
    }

    func testRegistrationIsPrivateVariableLengthAndOptOutNeedsNoDeviceToken() throws {
        let key = PushRegistration.installationKey()
        XCTAssertEqual(key.count, 64)
        XCTAssertNotEqual(key, PushRegistration.installationKey())
        let token = Data(0...36)
        let post = try PushRegistration.request(key: key, token: token)
        XCTAssertEqual(post.url?.absoluteString, "https://camiloymariana.co/api/avisos/registro")
        XCTAssertEqual(post.httpMethod, "POST")
        XCTAssertFalse(post.httpShouldHandleCookies)
        let body = try XCTUnwrap(JSONDecoder().decode([String:String].self, from: XCTUnwrap(post.httpBody)))
        XCTAssertEqual(body["key"], key)
        XCTAssertEqual(body["token"]?.count, token.count * 2)
        XCTAssertTrue(body["token"]?.hasPrefix("0001020304") == true)
        let remove = try PushRegistration.request(key: key, token: nil)
        XCTAssertEqual(remove.httpMethod, "DELETE")
        XCTAssertEqual(try JSONDecoder().decode([String:String].self, from: XCTUnwrap(remove.httpBody)), ["key":key])
        XCTAssertThrowsError(try PushRegistration.request(key: key, token: Data()))
        XCTAssertThrowsError(try PushRegistration.request(key: "invalid", token: nil))
    }

    @MainActor func testUnsubscribeComesAfterPendingRegistration() async throws {
        let log = RecordedEnrolments()
        let queue = RegistrationQueue { _, token in try await log.record(token) }
        let key = PushRegistration.installationKey()
        let registration = Task { await queue.update(key: key, token: Data([1])) }
        while !(await log.started) { await Task.yield() }
        let removed = await queue.update(key: key, token: nil)
        let registered = await registration.value
        let states = await log.states()
        XCTAssertTrue(registered && removed)
        XCTAssertEqual(states, [true, false])
    }
}
