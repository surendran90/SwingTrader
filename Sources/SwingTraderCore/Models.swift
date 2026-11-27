import Foundation

/// Account-level inputs (top block of the Excel sheet).
public struct AccountSettings: Codable, Equatable, Sendable {
    /// Total trading capital (funds).
    public var capital: Double = 500_000
    /// Max risk per trade, as a percent of capital (sheet default 3%).
    public var riskPercent: Double = 3
    /// Max number of simultaneously active trades (sheet uses 5).
    public var maxActiveTrades: Int = 5
    /// Live price refresh interval in seconds (0 = manual only).
    public var refreshSeconds: Int = 60

    public init() {}

    public var riskPerTrade: Double { capital * riskPercent / 100 }
}

public enum TradeStatus: String, Codable, Sendable { case active = "ACTIVE", closed = "CLOSED" }
public enum TradeResult: String, Sendable { case win = "WIN", loss = "LOSS", breakeven = "BE" }

/// One row of the sheet.
public struct Trade: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var symbol: String
    public var name: String
    public var buyPrice: Double
    public var stopLoss: Double
    public var target: Double
    public var quantity: Int
    public var sellPrice: Double?
    public var entryDate: Date
    public var exitDate: Date?
    public var notes: String

    public init(id: UUID = UUID(), symbol: String, name: String = "", buyPrice: Double, stopLoss: Double,
                target: Double, quantity: Int, sellPrice: Double? = nil, entryDate: Date = Date(),
                exitDate: Date? = nil, notes: String = "") {
        self.id = id; self.symbol = symbol; self.name = name; self.buyPrice = buyPrice
        self.stopLoss = stopLoss; self.target = target; self.quantity = quantity
        self.sellPrice = sellPrice; self.entryDate = entryDate; self.exitDate = exitDate; self.notes = notes
    }

    public var status: TradeStatus { (sellPrice ?? 0) > 0 ? .closed : .active }
    public var qty: Double { Double(quantity) }

    /// Buy − SL (sheet column "SL Points").
    public var slPoints: Double { buyPrice - stopLoss }
    public var slPercent: Double { buyPrice > 0 ? slPoints / buyPrice * 100 : 0 }
    /// Margin used = Qty × Buy.
    public var marginUsed: Double { qty * buyPrice }
    /// Loss if SL hits (negative number, like the sheet).
    public var maxLoss: Double { (stopLoss - buyPrice) * qty }
    /// Profit if target hits.
    public var maxProfit: Double { (target - buyPrice) * qty }
    /// Reward : risk of the plan.
    public var plannedRR: Double? { slPoints > 0 ? (target - buyPrice) / slPoints : nil }

    /// Realized P/L for a closed trade.
    public var realizedPL: Double? { sellPrice.flatMap { $0 > 0 ? ($0 - buyPrice) * qty : nil } }

    public func unrealizedPL(cmp: Double?) -> Double? {
        guard status == .active, let cmp, cmp > 0 else { return nil }
        return (cmp - buyPrice) * qty
    }

    /// Realized P/L if closed, otherwise mark-to-market P/L at CMP.
    public func netPL(cmp: Double?) -> Double? { realizedPL ?? unrealizedPL(cmp: cmp) }

    public func plPercent(cmp: Double?) -> Double? {
        guard let pl = netPL(cmp: cmp), marginUsed > 0 else { return nil }
        return pl / marginUsed * 100
    }

    /// R-multiple achieved (P/L ÷ initial risk).
    public func rMultiple(cmp: Double?) -> Double? {
        guard let pl = netPL(cmp: cmp), maxLoss < 0 else { return nil }
        return pl / -maxLoss
    }

    public var result: TradeResult? {
        guard let sell = sellPrice, sell > 0 else { return nil }
        if abs(sell - buyPrice) < 0.0001 { return .breakeven }
        return sell > buyPrice ? .win : .loss
    }

    public enum Alert: Sendable { case stopLossHit, targetHit }
    public func alert(cmp: Double?) -> Alert? {
        guard status == .active, let cmp, cmp > 0 else { return nil }
        if cmp <= stopLoss { return .stopLossHit }
        if cmp >= target { return .targetHit }
        return nil
    }
}

/// Position sizing for a new trade (the "Position Size / Proposed Qty" columns).
public struct PositionPlan: Equatable, Sendable {
    public let riskPerTrade: Double
    public let slPoints: Double
    public let slPercent: Double
    /// Risk/Trade ÷ SL points (unrounded, sheet "Position Size").
    public let positionSize: Double
    /// Qty allowed by risk alone.
    public let riskQty: Int
    /// Qty the available capital can buy.
    public let affordableQty: Int
    /// min(riskQty, affordableQty).
    public let proposedQty: Int
    public var cappedByCapital: Bool { affordableQty < riskQty }
    public let rewardPoints: Double?
    public let rr: Double?

    public static func make(buy: Double, stopLoss: Double, target: Double?, riskPerTrade: Double,
                            availableCapital: Double) -> PositionPlan? {
        guard buy > 0, stopLoss > 0, stopLoss < buy, riskPerTrade > 0 else { return nil }
        let sl = buy - stopLoss
        let size = riskPerTrade / sl
        let riskQty = Int(size.rounded(.down))
        let affordable = Int((max(availableCapital, 0) / buy).rounded(.down))
        let reward = target.flatMap { $0 > buy ? $0 - buy : nil }
        return PositionPlan(riskPerTrade: riskPerTrade, slPoints: sl, slPercent: sl / buy * 100,
                            positionSize: size, riskQty: riskQty, affordableQty: affordable,
                            proposedQty: min(riskQty, affordable), rewardPoints: reward,
                            rr: reward.map { $0 / sl })
    }
}

/// Dashboard numbers (row 3 of the sheet).
public struct PortfolioSummary: Equatable, Sendable {
    public var capital: Double = 0
    public var riskPerTrade: Double = 0
    public var activeTrades = 0
    public var remainingSlots = 0
    public var marginUsed: Double = 0
    public var capitalAvailable: Double = 0
    public var realizedPL: Double = 0
    public var unrealizedPL: Double = 0
    public var maxRisk: Double = 0
    public var maxProfit: Double = 0
    public var wins = 0
    public var losses = 0
    public var winRate: Double = 0
    /// Average win ÷ average loss on closed trades.
    public var avgWinLossRatio: Double = 0

    public init(settings: AccountSettings, trades: [Trade], quotes: [String: Quote]) {
        capital = settings.capital
        riskPerTrade = settings.riskPerTrade
        let active = trades.filter { $0.status == .active }
        let closed = trades.filter { $0.status == .closed }
        activeTrades = active.count
        remainingSlots = max(settings.maxActiveTrades - active.count, 0)
        marginUsed = active.reduce(0) { $0 + $1.marginUsed }
        capitalAvailable = capital - marginUsed
        realizedPL = closed.reduce(0) { $0 + ($1.realizedPL ?? 0) }
        unrealizedPL = active.reduce(0) { $0 + ($1.unrealizedPL(cmp: quotes[$1.symbol]?.price) ?? 0) }
        maxRisk = active.reduce(0) { $0 + $1.maxLoss }
        maxProfit = active.reduce(0) { $0 + $1.maxProfit }
        let winPLs = closed.filter { $0.result == .win }.compactMap(\.realizedPL)
        let lossPLs = closed.filter { $0.result == .loss }.compactMap(\.realizedPL)
        wins = winPLs.count
        losses = lossPLs.count
        winRate = wins + losses > 0 ? Double(wins) / Double(wins + losses) * 100 : 0
        if !winPLs.isEmpty, !lossPLs.isEmpty {
            let avgWin = winPLs.reduce(0, +) / Double(winPLs.count)
            let avgLoss = lossPLs.reduce(0, +) / Double(lossPLs.count)
            avgWinLossRatio = abs(avgWin / avgLoss)
        }
    }
}
