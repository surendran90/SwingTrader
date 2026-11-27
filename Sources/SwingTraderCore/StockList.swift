import Foundation

public struct NSEStock: Codable, Hashable, Identifiable, Sendable {
    public var id: String { symbol }
    public let symbol: String
    public let name: String
    public let series: String
    public let isin: String

    public init(symbol: String, name: String, series: String = "EQ", isin: String = "") {
        self.symbol = symbol; self.name = name; self.series = series; self.isin = isin
    }
}

/// NSE's master list of listed equities (archives.nseindia.com/content/equities/EQUITY_L.csv).
public enum StockList {
    public static let remoteURL = URL(string: "https://archives.nseindia.com/content/equities/EQUITY_L.csv")!

    /// Parses EQUITY_L.csv: SYMBOL,NAME OF COMPANY, SERIES, DATE OF LISTING, PAID UP VALUE, MARKET LOT, ISIN NUMBER, FACE VALUE
    public static func parse(_ csv: String) -> [NSEStock] {
        var out: [NSEStock] = []
        for (i, line) in csv.split(whereSeparator: \.isNewline).enumerated() {
            let cols = splitCSVLine(String(line)).map { $0.trimmingCharacters(in: .whitespaces) }
            guard cols.count >= 3 else { continue }
            if i == 0, cols[0].uppercased() == "SYMBOL" { continue }
            out.append(NSEStock(symbol: cols[0], name: cols[1], series: cols[2], isin: cols.count > 6 ? cols[6] : ""))
        }
        return out
    }

    static func splitCSVLine(_ line: String) -> [String] {
        var cols: [String] = [], cur = "", quoted = false
        for ch in line {
            if ch == "\"" { quoted.toggle() }
            else if ch == ",", !quoted { cols.append(cur); cur = "" }
            else { cur.append(ch) }
        }
        cols.append(cur)
        return cols
    }

    /// Ranked search on symbol and company name.
    public static func search(_ query: String, in stocks: [NSEStock], limit: Int = 40) -> [NSEStock] {
        let q = query.trimmingCharacters(in: .whitespaces).uppercased()
        guard !q.isEmpty else { return Array(stocks.prefix(limit)) }
        var scored: [(Int, NSEStock)] = []
        for s in stocks {
            let sym = s.symbol.uppercased(), name = s.name.uppercased()
            let score: Int
            if sym == q { score = 0 }
            else if sym.hasPrefix(q) { score = 1 }
            else if name.hasPrefix(q) { score = 2 }
            else if name.split(separator: " ").contains(where: { $0.hasPrefix(q) }) { score = 3 }
            else if sym.contains(q) || name.contains(q) { score = 4 }
            else { continue }
            scored.append((score, s))
        }
        return scored
            .sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1.symbol < $1.1.symbol }
            .prefix(limit).map(\.1)
    }
}
