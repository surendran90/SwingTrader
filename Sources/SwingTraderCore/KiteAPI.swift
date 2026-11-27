import Foundation
import CryptoKit

// MARK: - Response models (Kite Connect v3)

public struct KiteHolding: Decodable, Identifiable, Sendable, Equatable {
    public var id: String { exchange + ":" + tradingsymbol }
    public let tradingsymbol: String
    public let exchange: String
    public let isin: String?
    public let quantity: Int
    public let t1Quantity: Int?
    public let averagePrice: Double
    public let lastPrice: Double
    public let closePrice: Double?
    public let pnl: Double?
    public let dayChangePercentage: Double?

    /// Settled + T1 (bought yesterday, not yet settled).
    public var totalQuantity: Int { quantity + (t1Quantity ?? 0) }
    public var invested: Double { Double(totalQuantity) * averagePrice }
    public var currentValue: Double { Double(totalQuantity) * lastPrice }
}

public struct KitePosition: Decodable, Identifiable, Sendable, Equatable {
    public var id: String { exchange + ":" + tradingsymbol + ":" + product }
    public let tradingsymbol: String
    public let exchange: String
    public let product: String
    public let quantity: Int
    public let averagePrice: Double
    public let lastPrice: Double
    public let pnl: Double?
    public let overnightQuantity: Int?
    public let dayBuyQuantity: Int?
    public let dayBuyPrice: Double?
    public let daySellQuantity: Int?
    public let daySellPrice: Double?
}

public struct KitePositions: Decodable, Sendable {
    public let net: [KitePosition]
    public let day: [KitePosition]
}

public struct KiteMargins: Decodable, Sendable, Equatable {
    public struct Segment: Decodable, Sendable, Equatable {
        public struct Available: Decodable, Sendable, Equatable {
            public let cash: Double?
            public let openingBalance: Double?
            public let liveBalance: Double?
            public let collateral: Double?
            public let intradayPayin: Double?
        }
        public struct Utilised: Decodable, Sendable, Equatable {
            public let debits: Double?
        }
        /// Margin available to trade right now.
        public let net: Double
        public let available: Available?
        public let utilised: Utilised?
    }
    public let equity: Segment?
}

public struct KiteGTT: Decodable, Identifiable, Sendable {
    public struct Condition: Decodable, Sendable {
        public let exchange: String
        public let tradingsymbol: String
        public let triggerValues: [Double]
        public let lastPrice: Double?
    }
    public struct Order: Decodable, Sendable {
        public let transactionType: String
        public let quantity: Int?
        public let price: Double?
    }
    public let id: Int
    public let type: String
    public let status: String
    public let condition: Condition
    public let orders: [Order]
}

public struct KiteSession: Codable, Sendable, Equatable {
    public let accessToken: String
    public let userId: String
    public let userName: String?
    public var loginTime: Date?

    public init(accessToken: String, userId: String, userName: String?, loginTime: Date?) {
        self.accessToken = accessToken; self.userId = userId; self.userName = userName; self.loginTime = loginTime
    }

    /// Kite access tokens expire at 6:00 AM IST the next morning.
    public static func expiry(forLoginAt login: Date) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let sixAM = cal.date(bySettingHour: 6, minute: 0, second: 0, of: login)!
        return login < sixAM ? sixAM : cal.date(byAdding: .day, value: 1, to: sixAM)!
    }
    public var expiresAt: Date? { loginTime.map(Self.expiry(forLoginAt:)) }
    public func isValid(now: Date = Date()) -> Bool { expiresAt.map { now < $0 } ?? false }
}

// MARK: - Client

public enum KiteError: Error, LocalizedError, Equatable {
    case notConfigured
    case tokenExpired(String)
    case api(String)
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .notConfigured: "Kite API key/secret not set"
        case .tokenExpired(let m): "Kite session expired — log in again (\(m))"
        case .api(let m): "Kite: \(m)"
        case .http(let c): "Kite: HTTP \(c)"
        }
    }
}

public struct KiteClient: Sendable {
    public static let apiBase = "https://api.kite.trade"
    /// Any URL works as long as it matches the developer console; the app intercepts it before loading.
    public static let suggestedRedirectURL = "http://127.0.0.1/swingtrader"

    public let apiKey: String
    public let accessToken: String?

    public init(apiKey: String, accessToken: String? = nil) {
        self.apiKey = apiKey; self.accessToken = accessToken
    }

    public static func loginURL(apiKey: String) -> URL? {
        var c = URLComponents(string: "https://kite.zerodha.com/connect/login")!
        c.queryItems = [URLQueryItem(name: "v", value: "3"), URLQueryItem(name: "api_key", value: apiKey)]
        return apiKey.isEmpty ? nil : c.url
    }

    /// Pulls `request_token` out of the post-login redirect URL.
    public static func requestToken(from url: URL) -> String? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.first(where: { $0.name == "status" })?.value != "cancelled" else { return nil }
        return items.first(where: { $0.name == "request_token" })?.value.flatMap { $0.isEmpty ? nil : $0 }
    }

    public static func checksum(apiKey: String, requestToken: String, apiSecret: String) -> String {
        SHA256.hash(data: Data((apiKey + requestToken + apiSecret).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    static func describe(_ error: Error) -> String {
        switch error as? DecodingError {
        case .keyNotFound(let k, _): "missing \(k.stringValue)"
        case .typeMismatch(_, let c), .valueNotFound(_, let c), .dataCorrupted(let c):
            "bad " + c.codingPath.map(\.stringValue).joined(separator: ".")
        default: "unreadable"
        }
    }

    private struct Envelope<T: Decodable>: Decodable {
        let status: String
        let data: T?
        let message: String?
        let errorType: String?
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data, httpStatus: Int) throws -> T {
        let env: Envelope<T>
        do { env = try decoder.decode(Envelope<T>.self, from: data) }
        catch {
            // Error envelopes (status:"error") may not match T; try reading just the message.
            if let e = try? decoder.decode(Envelope<Bool>.self, from: data), e.status != "success" {
                if e.errorType == "TokenException" || httpStatus == 403 { throw KiteError.tokenExpired(e.message ?? "") }
                throw KiteError.api(e.message ?? "Request failed")
            }
            if httpStatus != 200 { throw KiteError.http(httpStatus) }
            throw KiteError.api("Unexpected response (\(describe(error)))")
        }
        if env.status != "success" || env.data == nil {
            let msg = env.message ?? "Request failed"
            if env.errorType == "TokenException" || httpStatus == 403 { throw KiteError.tokenExpired(msg) }
            throw KiteError.api(msg)
        }
        return env.data!
    }

    private func send<T: Decodable>(_ method: String, _ path: String, form: [String: String]? = nil) async throws -> T {
        var req = URLRequest(url: URL(string: Self.apiBase + path)!, timeoutInterval: 20)
        req.httpMethod = method
        req.setValue("3", forHTTPHeaderField: "X-Kite-Version")
        if let accessToken { req.setValue("token \(apiKey):\(accessToken)", forHTTPHeaderField: "Authorization") }
        if let form {
            var c = URLComponents(); c.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
            req.httpBody = c.percentEncodedQuery?.data(using: .utf8)
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        return try Self.decode(T.self, from: data, httpStatus: (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// Fields we need from POST /session/token. Kite sends `login_time` as text
    /// ("2026-11-27 22:30:00"), so it is deliberately not decoded.
    struct SessionResponse: Decodable {
        let accessToken: String
        let userId: String
        let userName: String?
    }

    static func session(from data: Data, httpStatus: Int, now: Date = Date()) throws -> KiteSession {
        let r = try decode(SessionResponse.self, from: data, httpStatus: httpStatus)
        return KiteSession(accessToken: r.accessToken, userId: r.userId, userName: r.userName, loginTime: now)
    }

    /// Exchanges the one-time request_token for a day-long access token.
    public func createSession(requestToken: String, apiSecret: String) async throws -> KiteSession {
        var req = URLRequest(url: URL(string: Self.apiBase + "/session/token")!, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("3", forHTTPHeaderField: "X-Kite-Version")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var c = URLComponents()
        c.queryItems = [
            URLQueryItem(name: "api_key", value: apiKey), URLQueryItem(name: "request_token", value: requestToken),
            URLQueryItem(name: "checksum", value: Self.checksum(apiKey: apiKey, requestToken: requestToken, apiSecret: apiSecret)),
        ]
        req.httpBody = c.percentEncodedQuery?.data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        return try Self.session(from: data, httpStatus: (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    public func holdings() async throws -> [KiteHolding] { try await send("GET", "/portfolio/holdings") }
    public func positions() async throws -> KitePositions { try await send("GET", "/portfolio/positions") }
    public func margins() async throws -> KiteMargins { try await send("GET", "/user/margins") }
    public func gtts() async throws -> [KiteGTT] { try await send("GET", "/gtt/triggers") }

    public func invalidateSession() async {
        guard let accessToken else { return }
        let path = "/session/token?api_key=\(apiKey)&access_token=\(accessToken)"
        let _: Bool? = try? await send("DELETE", path)
    }
}
