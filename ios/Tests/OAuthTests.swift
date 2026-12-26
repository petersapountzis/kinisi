// swiftc ios/Kinisi/OAuth.swift ios/Tests/OAuthTests.swift -o /tmp/kinisi-oauth && /tmp/kinisi-oauth
import Foundation
import CryptoKit

@main struct OAuthTests {
    @MainActor static func main() async throws {
        precondition(Connection.decode(Data("personal".utf8)) == Connection(provider: "Garmin", key: "personal"))
        precondition((try? OAuth(settings: [:])) == nil)
        precondition(Connection.providers == ["Garmin", "Fitbit"])
        precondition(Connection.decode(Data("WHOOP\nlegacy".utf8)) == nil)
        let retired = try Connection(provider: "WHOOP", key: "old", refresh: "r").encoded()
        precondition(Connection.decode(retired) == nil)
        let oauth = try OAuth(settings: ["GoogleClientID":"demo.apps.googleusercontent.com"])
        let items = URLComponents(url: oauth.authorization, resolvingAgainstBaseURL: false)!.queryItems!
        let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value!) })
        let state = query["state"]!
        let base = "com.googleusercontent.apps.demo:/oauth2redirect"
        precondition(query["redirect_uri"] == base)
        precondition(query["scope"] == "https://www.googleapis.com/auth/googlehealth.activity_and_fitness.readonly")
        precondition(query["code_challenge_method"] == "S256" && query["access_type"] == "offline")
        let callback = base + "?state=" + state
        for bad in [callback, callback+"&code=a&code=b", callback+"&code=a&state=b",
                    callback+"&code=a#fragment", callback+"&error=denied&code=a",
                    base+"?state=fake&code=a", "wrong"+callback+"&code=a",
                    base+"/other?state="+state+"&code=a"] {
            precondition((try? oauth.exchange(URL(string: bad)!)) == nil)
        }
        do {
            _ = try oauth.exchange(URL(string: callback+"&error=access_denied")!)
            fatalError()
        } catch is CancellationError {}
        let request = try oauth.exchange(URL(string: callback+"&code=a%2Bb")!)
        let body = String(decoding: request.httpBody!, as: UTF8.self)
        precondition(body.contains("code=a%2Bb") && !body.contains("secret"))
        precondition(request.url!.absoluteString == "https://oauth2.googleapis.com/token")
        let verifier = URLComponents(string: "?"+body)!.queryItems!.first { $0.name == "code_verifier" }!.value!
        let digest = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").dropLast()
        precondition(digest == query["code_challenge"]!)
        func reply(_ json: String, _ status: Int = 200) -> (Data, URLResponse) {
            (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        let first = try await oauth.tokens(request) { _ in
            reply(#"{"access_token":"old","refresh_token":"r","expires_in":30}"#)
        }
        let data = try first.encoded()
        precondition(Connection.decode(data) == first)
        let session = TokenSession()
        var calls = 0
        var saved: [Connection] = []
        @MainActor @Sendable func valid(_ current: Connection) async throws -> Connection {
            try await session.valid(current, save: { saved.append($0) }) { token in
                calls += 1
                try await Task.sleep(nanoseconds: 10_000_000)
                return try await oauth.tokens(oauth.renew(token), previous: token) { request in
                    precondition(String(decoding: request.httpBody!, as: UTF8.self).contains("refresh_token=r"))
                    return reply(#"{"access_token":"new","expires_in":3600}"#)
                }
            }
        }
        async let a = valid(first)
        async let b = valid(first)
        let (one,two) = try await (a,b)
        precondition(one == two && saved == [one] && calls == 1 && one.key == "new")
        precondition(one.refresh == "r")
        _ = try await valid(one)
        let legacy = Connection.decode(Data("Fitbit\nlegacy".utf8))!
        let unchanged = try await valid(legacy)
        precondition(unchanged.key == "legacy" && unchanged.provider == "Fitbit" && calls == 1)
        do {
            _ = try await session.valid(first, save: { _ in fatalError() }) { _ in
                session.invalidate()
                return one
            }
            fatalError()
        } catch is CancellationError {}
        do {
            _ = try await session.valid(first, save: { _ in fatalError() }) { _ in
                throw URLError(.notConnectedToInternet)
            }
            fatalError()
        } catch URLError.notConnectedToInternet {}
        do {
            _ = try await oauth.tokens(oauth.renew("r"), previous: "r") { _ in
                reply(#"{"error":"invalid_grant"}"#, 400)
            }
            fatalError()
        } catch SignInError.revoked {}
        print("OAuth checks passed")
    }
}
