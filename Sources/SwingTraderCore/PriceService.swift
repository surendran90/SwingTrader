import Foundation

public struct Quote: Codable, Equatable, Sendable {
    public var price: Double
    public var previousClose: Double?
    public var dayHigh: Double?
    public var dayLow: Double?
    public var time: Date

    public init(price: Double, previousClose: Double? = nil, dayHigh: Double? = nil, dayLow: Double? = nil, time: Date = Date()) {
        self.price = price; self.previousClose = previousClose; self.dayHigh = dayHigh; self.dayLow = dayLow; self.time = time
    }

    public var change: Double? { previousClose.map { price - $0 } }
    public var changePercent: Double? {
        guard let pc = previousClose, pc > 0 else { return nil }
        return (price - pc) / pc * 100
    }
}

/// Fetches NSE prices from Yahoo Finance's public chart endpoint (SYMBOL.NS). Delayed by a few minutes at most.
public enum PriceService {
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Safari/537.36"

    public enum PriceError: Error, LocalizedError {
        case badResponse(String)
        public var errorDescription: String? {
            if case .badResponse(let s) = self { return "No price for \(s)" }
            return nil
        }
    }

    static func url(for symbol: String) -> URL {
        let enc = (symbol + ".NS").addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: ".-"))) ?? symbol
        return URL(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(enc)?interval=1d&range=1d")!
    }

    public static func parseChart(_ data: Data, symbol: String) throws -> Quote {
        struct Root: Decodable { let chart: Chart }
        struct Chart: Decodable { let result: [Result]? }
        struct Result: Decodable { let meta: Meta }
        struct Meta: Decodable {
            let regularMarketPrice: Double?
            let chartPreviousClose: Double?
            let previousClose: Double?
            let regularMarketDayHigh: Double?
            let regularMarketDayLow: Double?
            let regularMarketTime: Double?
        }
        guard let meta = try JSONDecoder().decode(Root.self, from: data).chart.result?.first?.meta,
              let price = meta.regularMarketPrice else { throw PriceError.badResponse(symbol) }
        return Quote(price: price, previousClose: meta.previousClose ?? meta.chartPreviousClose,
                     dayHigh: meta.regularMarketDayHigh, dayLow: meta.regularMarketDayLow,
                     time: meta.regularMarketTime.map { Date(timeIntervalSince1970: $0) } ?? Date())
    }

    public static func fetch(_ symbol: String) async throws -> Quote {
        var req = URLRequest(url: url(for: symbol), timeoutInterval: 15)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw PriceError.badResponse(symbol) }
        return try parseChart(data, symbol: symbol)
    }

    /// Fetches several symbols concurrently; failures are reported separately.
    public static func fetchAll(_ symbols: [String]) async -> (quotes: [String: Quote], failed: [String]) {
        await withTaskGroup(of: (String, Quote?).self) { group in
            for s in Set(symbols) { group.addTask { (s, try? await fetch(s)) } }
            var quotes: [String: Quote] = [:], failed: [String] = []
            for await (s, q) in group {
                if let q { quotes[s] = q } else { failed.append(s) }
            }
            return (quotes, failed.sorted())
        }
    }

    public static func downloadStockList() async throws -> String {
        var req = URLRequest(url: StockList.remoteURL, timeoutInterval: 30)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let s = String(data: data, encoding: .utf8),
              s.hasPrefix("SYMBOL") else { throw PriceError.badResponse("NSE list") }
        return s
    }
}
