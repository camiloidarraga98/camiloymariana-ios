import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum MarketEvent: Sendable {
    case ready
    case catalog
    case purchases
    case list(SharedShoppingList)

    init(data: Data) throws {
        struct Envelope: Decodable {
            let type: String
            let list: SharedShoppingList?
        }
        let message = try JSONDecoder().decode(Envelope.self, from: data)
        switch message.type {
        case "ready": self = .ready
        case "catalog": self = .catalog
        case "purchases": self = .purchases
        case "list":
            guard let list = message.list else { throw CatalogError.invalidResponse }
            self = .list(try list.validated())
        default: throw CatalogError.invalidResponse
        }
    }
}

protocol MarketEventSource: Sendable {
    @MainActor func listen(_ receive: (MarketEvent) -> Void) async throws
}

extension LiveCatalogAPI: MarketEventSource {
    var liveURL: URL? {
        var parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        parts?.scheme = baseURL.scheme == "https" ? "wss" : "ws"
        parts?.path = "/api/live"
        parts?.query = nil
        parts?.fragment = nil
        return parts?.url
    }

    @MainActor func listen(_ receive: (MarketEvent) -> Void) async throws {
        guard let liveURL else { throw CatalogError.invalidResponse }
        let socket = URLSession.shared.webSocketTask(with: liveURL)
        socket.maximumMessageSize = 2 * 1024 * 1024
        socket.resume()
        // A half-open mobile connection may never report a close frame.
        var awaitingReply = true
        let monitor = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(10))
                if awaitingReply {
                    socket.cancel(with: .goingAway, reason: nil)
                    return
                }
                try await Task.sleep(for: .seconds(10))
                awaitingReply = true
                do { try await socket.send(.string("ping")) }
                catch {
                    socket.cancel(with: .goingAway, reason: nil)
                    return
                }
            }
        }
        defer {
            monitor.cancel()
            socket.cancel(with: .goingAway, reason: nil)
        }
        try await withTaskCancellationHandler {
            while !Task.isCancelled {
                let frame = try await socket.receive()
                try Task.checkCancellation()
                let data: Data
                switch frame {
                case .string("pong"):
                    awaitingReply = false
                    continue
                case .string(let text): data = Data(text.utf8)
                case .data(let bytes): data = bytes
                @unknown default: throw CatalogError.invalidResponse
                }
                let event = try MarketEvent(data: data)
                if case .ready = event { awaitingReply = false }
                receive(event)
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }
}
