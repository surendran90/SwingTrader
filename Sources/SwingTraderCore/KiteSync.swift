import Foundation

/// Current delivery holding of one stock in Kite (holdings + today's CNC/MTF trades).
public struct KiteLot: Equatable, Sendable {
    public var symbol: String
    public var quantity: Int
    public var averagePrice: Double
    public var lastPrice: Double
    public var soldTodayQuantity: Int = 0
    public var soldTodayPrice: Double?

    public init(symbol: String, quantity: Int, averagePrice: Double, lastPrice: Double,
                soldTodayQuantity: Int = 0, soldTodayPrice: Double? = nil) {
        self.symbol = symbol; self.quantity = quantity; self.averagePrice = averagePrice
        self.lastPrice = lastPrice; self.soldTodayQuantity = soldTodayQuantity; self.soldTodayPrice = soldTodayPrice
    }
}

public enum KiteSync {
    static let deliveryProducts: Set<String> = ["CNC", "MTF"]
    static let equityExchanges: Set<String> = ["NSE", "BSE"]

    /// Combines holdings with today's delivery buys/sells into one lot per symbol.
    public static func lots(holdings: [KiteHolding], positions: [KitePosition]) -> [String: KiteLot] {
        var out: [String: KiteLot] = [:]
        for h in holdings where h.totalQuantity > 0 {
            if var l = out[h.tradingsymbol] {   // same stock on NSE and BSE
                let q = l.quantity + h.totalQuantity
                l.averagePrice = (Double(l.quantity) * l.averagePrice + h.invested) / Double(q)
                l.quantity = q
                out[h.tradingsymbol] = l
            } else {
                out[h.tradingsymbol] = KiteLot(symbol: h.tradingsymbol, quantity: h.totalQuantity,
                                               averagePrice: h.averagePrice, lastPrice: h.lastPrice)
            }
        }
        for p in positions where deliveryProducts.contains(p.product) && equityExchanges.contains(p.exchange) {
            // Only today's activity: overnight delivery positions already sit in holdings.
            let buyQ = p.dayBuyQuantity ?? 0, sellQ = p.daySellQuantity ?? 0
            guard buyQ > 0 || sellQ > 0 else { continue }
            var l = out[p.tradingsymbol] ?? KiteLot(symbol: p.tradingsymbol, quantity: 0, averagePrice: 0, lastPrice: p.lastPrice)
            if buyQ > 0 {
                let price = p.dayBuyPrice ?? p.averagePrice
                l.averagePrice = (Double(l.quantity) * l.averagePrice + Double(buyQ) * price) / Double(l.quantity + buyQ)
                l.quantity += buyQ
            }
            if sellQ > 0 {
                l.quantity -= sellQ
                l.soldTodayQuantity += sellQ
                l.soldTodayPrice = p.daySellPrice
            }
            if l.lastPrice <= 0 { l.lastPrice = p.lastPrice }
            out[p.tradingsymbol] = l
        }
        return out
    }

    /// Stop loss / target per symbol from active SELL GTTs.
    public static func stopsAndTargets(from gtts: [KiteGTT]) -> [String: (stopLoss: Double?, target: Double?)] {
        var out: [String: (stopLoss: Double?, target: Double?)] = [:]
        for g in gtts where g.status == "active" && g.orders.contains(where: { $0.transactionType == "SELL" }) {
            let sym = g.condition.tradingsymbol
            var entry = out[sym] ?? (nil, nil)
            let values = g.condition.triggerValues.sorted()
            if g.type == "two-leg", values.count >= 2 {
                entry.stopLoss = values.first; entry.target = values.last
            } else if let v = values.first {
                if let ltp = g.condition.lastPrice, v > ltp { entry.target = v } else { entry.stopLoss = v }
            }
            out[sym] = entry
        }
        return out
    }

    public struct Result: Sendable {
        public var trades: [Trade]
        public var added: [String] = []
        public var updated: [String] = []
        public var closed: [String] = []
        public var summary: String {
            var parts: [String] = []
            if !added.isEmpty { parts.append("added \(added.joined(separator: ", "))") }
            if !updated.isEmpty { parts.append("updated \(updated.joined(separator: ", "))") }
            if !closed.isEmpty { parts.append("closed \(closed.joined(separator: ", "))") }
            return parts.isEmpty ? "No changes" : parts.joined(separator: "; ")
        }
    }

    /// Updates the app's trades so active trades mirror what is actually held in Kite.
    /// - Manual trades for stocks not held in Kite (planned trades) are left alone.
    /// - Kite-linked trades whose stock is no longer held are closed.
    public static func apply(trades: [Trade], lots: [String: KiteLot], gtts: [KiteGTT], quotes: [String: Double],
                             autoAdd: Bool, ignored: Set<String>, name: (String) -> String,
                             now: Date = Date()) -> Result {
        var result = Result(trades: trades)
        let plans = stopsAndTargets(from: gtts)
        var seen = Set<String>()

        for i in result.trades.indices where result.trades[i].status == .active {
            var t = result.trades[i]
            let sym = t.symbol
            guard !ignored.contains(sym), !seen.contains(sym) else { continue }
            seen.insert(sym)
            let before = t
            if let lot = lots[sym], lot.quantity > 0 {
                t.quantity = lot.quantity
                t.buyPrice = round2(lot.averagePrice)
                t.kiteLinked = true
                if let p = plans[sym] {
                    if let sl = p.stopLoss { t.stopLoss = sl }
                    if let tg = p.target { t.target = tg }
                }
                if t != before { result.updated.append(sym) }
            } else if t.kiteLinked {
                let lot = lots[sym]
                if let p = lot?.soldTodayPrice, (lot?.soldTodayQuantity ?? 0) > 0 {
                    t.sellPrice = p
                    t.notes = appendNote(t.notes, "Closed by Kite sync (today's sell price).")
                } else {
                    t.sellPrice = quotes[sym] ?? lot?.lastPrice ?? t.buyPrice
                    t.notes = appendNote(t.notes, "Closed by Kite sync — exit price estimated from CMP, edit if needed.")
                }
                t.exitDate = now
                result.closed.append(sym)
            }
            result.trades[i] = t
        }

        guard autoAdd else { return result }
        for lot in lots.values.sorted(by: { $0.symbol < $1.symbol })
        where lot.quantity > 0 && !seen.contains(lot.symbol) && !ignored.contains(lot.symbol) {
            let p = plans[lot.symbol]
            result.trades.append(Trade(symbol: lot.symbol, name: name(lot.symbol), buyPrice: round2(lot.averagePrice),
                                       stopLoss: p?.stopLoss ?? 0, target: p?.target ?? 0, quantity: lot.quantity,
                                       entryDate: now, notes: "Imported from Kite", kiteLinked: true))
            result.added.append(lot.symbol)
        }
        return result
    }

    static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    static func appendNote(_ notes: String, _ note: String) -> String { notes.isEmpty ? note : notes + "\n" + note }
}
