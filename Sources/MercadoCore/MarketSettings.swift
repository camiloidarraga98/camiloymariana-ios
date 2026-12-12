import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A reversible removal affects history and statistics. The receipt ID stays
/// valid for stock, consumption reports and clients from earlier releases.
@MainActor @Observable public final class MarketSettings {
    private struct Snapshot: Decodable {
        let revision: Int
        let stores: [String]
        let trash: Set<UUID>
    }
    private struct Command: Encodable {
        let kind: String
        let revision: Int
        var stores: [String]?
        var id: UUID?
        var confirmed: Bool?
    }
    private let transport: any HTTPTransport
    private let endpoint = LiveCatalogAPI.productionURL.appendingPathComponent("api/configuracion")
    public private(set) var revision = -1
    public private(set) var stores = PurchaseStore.suggestedStores
    public private(set) var trash = Set<UUID>()
    public private(set) var saving = false
    public private(set) var offline = false
    public var error: String?
    public var ready: Bool { revision >= 0 && !offline && !saving }

    public init(transport: any HTTPTransport = URLSessionTransport()) {
        self.transport = transport
    }

    private func request(_ command: Command?) async throws {
        var req = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let command {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(command)
        }
        let (data, response) = try await transport.data(for: req)
        guard response.url == endpoint, response.statusCode == 200 else { throw CatalogError.http(response.statusCode) }
        let value = try JSONDecoder().decode(Snapshot.self, from: data)
        guard value.revision >= 0, value.revision > (command?.revision ?? -1),
              value.stores.count <= 40, value.stores.allSatisfy({ (1...60).contains($0.trimmed.count) }),
              Set(value.stores).count == value.stores.count else { throw CatalogError.invalidResponse }
        offline = false
        if value.revision > revision {
            stores = value.stores
            trash = value.trash
            revision = value.revision
        }
    }

    public func refresh() async {
        let started = revision
        do { try await request(nil) }
        catch { if !Task.isCancelled && revision == started { offline = true } }
    }

    private func write(_ command: Command) async -> Bool {
        guard ready else { return false }
        guard command.revision == revision else {
            error = "La configuración cambió. Revisa las opciones actuales."
            return false
        }
        error = nil
        saving = true
        defer { saving = false }
        do { try await request(command); return true }
        catch CatalogError.http(409) {
            error = "Alguien cambió la configuración. Revisa la última versión."
        } catch {
            self.error = "No pudimos confirmar el cambio. Comprueba la conexión y vuelve a intentarlo."
        }
        await refresh()
        return false
    }

    @discardableResult public func saveStores(_ names: [String], replacing revision: Int) async -> Bool {
        let clean = names.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let keys = clean.map(\.searchKey)
        guard clean.count <= 40, Set(keys).count == clean.count,
              clean.allSatisfy({ (1...60).contains($0.unicodeScalars.count) }),
              !keys.contains(where: { ["otra tienda", "elige una tienda", "—"].contains($0) }) else {
            error = "Usa hasta 40 nombres distintos, de 1 a 60 caracteres. «Otra tienda» es una opción reservada."
            return false
        }
        return await write(Command(kind: "stores", revision: revision, stores: clean))
    }

    @discardableResult public func move(_ id: UUID, toTrash: Bool, replacing revision: Int) async -> Bool {
        await write(Command(kind: toTrash ? "trash" : "restore", revision: revision, id: id, confirmed: true))
    }
}
