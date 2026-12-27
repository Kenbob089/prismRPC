import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Optional: a server re-sends the status so it lasts beyond Discord's 20 minutes.
/// Only used while the user has it switched on.
enum StayOnline {
    static var server = "https://prism-bridge.kenbob.workers.dev"

    static let options: [(minutes: Int, label: String)] = [
        (0, "Off"), (60, "1 hour"), (240, "4 hours"), (720, "12 hours"),
        (1440, "24 hours"), (10_080, "7 days")
    ]

    struct Failure: LocalizedError {
        let status: Int
        var errorDescription: String? {
            status == 429
                ? "The Stay online server is busy, so it will try again the next time Prism sends."
                : "Stay online didn't work (server HTTP \(status))."
        }
    }

    static func start(_ activity: DiscordActivity, session: String, token: String, minutes: Int,
                      rotation: [DiscordActivity] = [], interval: Int = 300,
                      browser: Bool = false, icon: String? = nil) async throws {
        struct Body: Encodable {
            let activity: DiscordActivity
            let session: String
            let until: Int
            let rotation: [DiscordActivity]?
            let interval: Int?
            /// Lets Safari's extension put the website in the status.
            let sites: Bool
            /// The status is Safari's own, so a website takes its place.
            let browser: Bool
            /// Safari's picture, for the website status.
            let icon: String?
        }
        struct Reply: Decodable {
            let until: Int
            let key: String?
        }
        let until = Int(Date().timeIntervalSince1970) + minutes * 60
        let rotates = rotation.count > 1
        let body = try JSONEncoder().encode(Body(activity: activity, session: session, until: until,
                                                 rotation: rotates ? rotation : nil,
                                                 interval: rotates ? interval : nil,
                                                 sites: PrismStorage.siteDetection,
                                                 browser: browser, icon: icon))
        let data = try await send("stay", method: "PUT", token: token, body: body)
        let reply = try? JSONDecoder().decode(Reply.self, from: data)
        if let key = reply?.key { PrismStorage.stayKey = key }
        let granted = reply?.until ?? until
        PrismStorage.stayUntil = Date(timeIntervalSince1970: TimeInterval(granted))
        PrismStorage.serverRotating = rotates
        PrismStorage.log("Stay online until \(PrismStorage.stayUntil?.formatted(date: .abbreviated, time: .shortened) ?? "?")")
    }

    /// The page that hands Safari's extension its code.
    static func connectPage(token: String) async throws -> URL {
        struct Reply: Decodable { let key: String }
        let data = try await send("site/key", method: "GET", token: token)
        let key = try JSONDecoder().decode(Reply.self, from: data).key
        PrismStorage.stayKey = key
        guard let url = URL(string: "\(server)/connect#\(key)") else { throw Failure(status: 0) }
        return url
    }

    static func report(token: String) async -> [String] {
        struct Event: Decodable {
            let at: Double
            let text: String
        }
        struct Reply: Decodable {
            let active: Bool
            let until: Double?
            let events: [Event]
        }
        guard let data = try? await send("stay", method: "GET", token: token),
              let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return [] }
        func time(_ seconds: Double) -> String {
            Date(timeIntervalSince1970: seconds).formatted(date: .abbreviated, time: .shortened)
        }
        let now = reply.active ? "Keeping a status until \(time(reply.until ?? 0))" : "Not keeping a status"
        return [now] + reply.events.reversed().map { "\(time($0.at / 1000))  \($0.text)" }
    }

    /// `keepStatus` leaves the current status up to lapse on its own.
    /// Returns true if the server was holding a status and has taken it down.
    @discardableResult
    static func stop(token: String, keepStatus: Bool) async throws -> Bool {
        struct Reply: Decodable {
            let removed: Bool?
            let sessions: [String]?
        }
        let data = try await send(keepStatus ? "stay?keep=1" : "stay", method: "DELETE", token: token)
        PrismStorage.stayUntil = nil
        PrismStorage.serverRotating = false
        let reply = try? JSONDecoder().decode(Reply.self, from: data)
        // Discord can turn the server away, so this device deletes these too.
        for session in reply?.sessions ?? [] where !PrismStorage.staleSessions.contains(session) {
            PrismStorage.staleSessions.append(session)
        }
        return reply?.removed ?? false
    }

    private static func send(_ path: String, method: String, token: String, body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: URL(string: "\(server)/\(path)")!)
        request.httpMethod = method
        request.timeoutInterval = method == "DELETE" ? 8 : 15
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        // Lets the server stop without having to ask Discord who this is.
        if method == "DELETE", let key = PrismStorage.stayKey { request.setValue(key, forHTTPHeaderField: "X-Prism-Key") }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else { throw Failure(status: status) }
        return data
    }
}
