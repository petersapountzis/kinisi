import CryptoKit
import Foundation

struct Connection: Codable, Equatable {
    let provider: String
    let key: String
    var refresh: String?
    var expires: Date?

    static func decode(_ data: Data) -> Self? {
        guard let raw = String(data: data, encoding: .utf8), !raw.isEmpty else { return nil }
        let parts = raw.components(separatedBy: "\n")
        if parts.count == 1 { return Connection(provider: "Garmin", key: raw) }
        guard parts.count == 2, !parts[1].isEmpty else { return nil }
        if parts[0] == "OAuth1" {
            return try? JSONDecoder().decode(Self.self, from: Data(parts[1].utf8))
        }
        guard ["Garmin", "Fitbit", "WHOOP"].contains(parts[0]) else { return nil }
        return Connection(provider: parts[0], key: parts[1])
    }

    func encoded() throws -> Data {
        Data("OAuth1\n".utf8) + (try JSONEncoder().encode(self))
    }
}

enum SignInError: String, LocalizedError {
    case configuration = "Sign-in isn’t configured for this service."
    case callback = "Couldn’t verify the sign-in response."
    case revoked = "Sign in again and allow workout access."
    case unavailable = "Couldn’t contact the service. Try again later."
    var errorDescription: String? { rawValue }
}

private extension Data {
    var urlSafe: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

struct OAuth {
    let provider: String
    let client: String
    let origin: String
    private let verifier = Data(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }).urlSafe
    private var challenge: String { Data(SHA256.hash(data: Data(verifier.utf8))).urlSafe }
    private let nonce = UUID().uuidString
    private var google: Bool { provider == "Fitbit" }
    private var state: String { google ? nonce : challenge }
    var scheme: String { google ? client.split(separator: ".").reversed().joined(separator: ".") : "kinisi-whoop" }
    private var callback: String { scheme + ":/oauth2redirect" }
    private var redirect: String { google ? callback : origin + "/callback" }

    init(_ provider: String, settings: [String: Any] = Bundle.main.infoDictionary ?? [:]) throws {
        self.provider = provider
        client = settings[provider == "Fitbit" ? "GoogleClientID" : "WhoopClientID"] as? String ?? ""
        origin = settings["WhoopOrigin"] as? String ?? ""
        guard !client.isEmpty else { throw SignInError.configuration }
        if google {
            guard client.hasSuffix(".apps.googleusercontent.com") else { throw SignInError.configuration }
        } else {
            guard provider == "WHOOP", let url = URL(string: origin), url.scheme == "https",
                  url.host != nil, url.absoluteString == "https://" + (url.host ?? "") else {
                throw SignInError.configuration
            }
        }
    }

    var authorization: URL {
        var url = URLComponents(string: google ? "https://accounts.google.com/o/oauth2/v2/auth" :
                                "https://api.prod.whoop.com/oauth/oauth2/auth")!
        var fields = ["response_type":"code", "client_id":client, "redirect_uri":redirect, "state":state,
                      "scope":google ? "https://www.googleapis.com/auth/googlehealth.activity_and_fitness.readonly" : "read:workout offline"]
        if google {
            fields["code_challenge"] = challenge
            fields["code_challenge_method"] = "S256"
            fields["access_type"] = "offline"
            fields["prompt"] = "consent"
        }
        url.queryItems = fields.map(URLQueryItem.init)
        return url.url!
    }

    func exchange(_ url: URL) throws -> URLRequest {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.fragment == nil, url.absoluteString.components(separatedBy: "?").first == callback,
              let items = parts.queryItems, Set(items.map(\.name)).count == items.count,
              items.first(where: { $0.name == "state" })?.value == state else { throw SignInError.callback }
        let code = items.first { $0.name == "code" }
        if let error = items.first(where: { $0.name == "error" }) {
            if code == nil && error.value == "access_denied" { throw CancellationError() }
            throw SignInError.callback
        }
        guard let value = code?.value, !value.isEmpty else { throw SignInError.callback }
        return request(["grant_type":"authorization_code", "code":value, "code_verifier":verifier, "redirect_uri":redirect])
    }

    func renew(_ refresh: String) -> URLRequest {
        request(["grant_type":"refresh_token", "refresh_token":refresh])
    }

    private func request(_ fields: [String:String]) -> URLRequest {
        var request = URLRequest(url: URL(string: google ? "https://oauth2.googleapis.com/token" : origin + "/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = (fields.merging(["client_id":client]) { _, new in new }).map(URLQueryItem.init)
        request.httpBody = Data(body.percentEncodedQuery!.replacingOccurrences(of: "+", with: "%2B").utf8)
        return request
    }

    func tokens(_ request: URLRequest, previous: String? = nil,
                send: (URLRequest) async throws -> (Data, URLResponse) = {
                    try await URLSession.shared.data(for: $0, delegate: NoRedirect())
                }) async throws -> Connection {
        struct Response: Decodable {
            let access_token, refresh_token, error: String?
            let expires_in: Int?
        }
        let (data, response) = try await send(request)
        let result = try? JSONDecoder().decode(Response.self, from: data)
        if result?.error == "invalid_grant" { throw SignInError.revoked }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let key = result?.access_token, !key.isEmpty, let seconds = result?.expires_in, seconds > 0
        else { throw SignInError.unavailable }
        guard let refresh = result?.refresh_token ?? previous, !refresh.isEmpty else { throw SignInError.revoked }
        return Connection(provider: provider, key: key, refresh: refresh, expires: Date().addingTimeInterval(Double(seconds)))
    }
}

// Serialize Keychain changes on the main actor. All waiters share one rotating grant.
@MainActor final class TokenSession {
    private var pending: Task<Connection, Error>?
    private(set) var generation = UUID()

    func invalidate() {
        generation = UUID()
        pending?.cancel()
        pending = nil
    }

    func valid(_ current: Connection, save: @escaping (Connection) throws -> Void,
               refresh: @escaping (String) async throws -> Connection) async throws -> Connection {
        guard let token = current.refresh, let expires = current.expires,
              expires.timeIntervalSinceNow <= 90 else { return current }
        if let pending { return try await pending.value }
        let start = generation
        let task = Task {
            let next = try await refresh(token)
            guard generation == start else { throw CancellationError() }
            try save(next)
            return next
        }
        pending = task
        defer { if generation == start { pending = nil } }
        return try await task.value
    }
}
