import XCTest
@testable import SwingTraderCore

final class CalculationTests: XCTestCase {
    /// Values from row 8 of SwingTrade.xlsx: capital 436147, risk 3%, buy 987.05, SL 977.3, target 1025.95, qty 348.
    func testMatchesSpreadsheetRow() {
        var s = AccountSettings()
        s.capital = 436_147; s.riskPercent = 3
        XCTAssertEqual(s.riskPerTrade, 13_084.41, accuracy: 0.001)

        let plan = PositionPlan.make(buy: 987.05, stopLoss: 977.3, target: 1025.95,
                                     riskPerTrade: s.riskPerTrade, availableCapital: 1e9)!
        XCTAssertEqual(plan.positionSize, 1341.9907692, accuracy: 0.0001) // sheet G8
        XCTAssertEqual(plan.riskQty, 1341)
        XCTAssertEqual(plan.proposedQty, 1341)

        let t = Trade(symbol: "X", buyPrice: 987.05, stopLoss: 977.3, target: 1025.95, quantity: 348)
        XCTAssertEqual(t.marginUsed, 343_493.4, accuracy: 0.001)   // K8
        XCTAssertEqual(t.maxLoss, -3393, accuracy: 0.001)          // M8
        XCTAssertEqual(t.maxProfit, 13_537.2, accuracy: 0.001)     // N8
        XCTAssertEqual(t.status, .active)
    }

    func testProposedQtyCappedByCapital() {
        let plan = PositionPlan.make(buy: 1000, stopLoss: 990, target: nil, riskPerTrade: 10_000, availableCapital: 200_000)!
        XCTAssertEqual(plan.riskQty, 1000)
        XCTAssertEqual(plan.affordableQty, 200)
        XCTAssertEqual(plan.proposedQty, 200)
        XCTAssertTrue(plan.cappedByCapital)
    }

    func testInvalidStopLoss() {
        XCTAssertNil(PositionPlan.make(buy: 100, stopLoss: 100, target: 120, riskPerTrade: 1000, availableCapital: 1e6))
    }

    func testSummaryAndResults() {
        var s = AccountSettings(); s.capital = 100_000; s.maxActiveTrades = 5
        let trades = [
            Trade(symbol: "A", buyPrice: 100, stopLoss: 95, target: 110, quantity: 100),
            Trade(symbol: "B", buyPrice: 200, stopLoss: 190, target: 230, quantity: 10, sellPrice: 220),
            Trade(symbol: "C", buyPrice: 50, stopLoss: 45, target: 60, quantity: 100, sellPrice: 45),
        ]
        let sum = PortfolioSummary(settings: s, trades: trades, quotes: ["A": Quote(price: 104)])
        XCTAssertEqual(sum.activeTrades, 1)
        XCTAssertEqual(sum.remainingSlots, 4)
        XCTAssertEqual(sum.marginUsed, 10_000)
        XCTAssertEqual(sum.capitalAvailable, 90_000)
        XCTAssertEqual(sum.unrealizedPL, 400)
        XCTAssertEqual(sum.realizedPL, 200 - 500)
        XCTAssertEqual(sum.wins, 1); XCTAssertEqual(sum.losses, 1)
        XCTAssertEqual(sum.winRate, 50)
        XCTAssertEqual(sum.avgWinLossRatio, 0.4, accuracy: 1e-9)
        XCTAssertEqual(trades[1].result, .win)
        XCTAssertEqual(trades[2].result, .loss)
        XCTAssertEqual(trades[0].alert(cmp: 94), .stopLossHit)
        XCTAssertEqual(trades[0].alert(cmp: 111), .targetHit)
    }

    func testStockListParseAndSearch() {
        let csv = """
        SYMBOL,NAME OF COMPANY, SERIES, DATE OF LISTING, PAID UP VALUE, MARKET LOT, ISIN NUMBER, FACE VALUE
        TATACHEM,Tata Chemicals Limited,EQ,01-JAN-2000,10,1,INE092A01019,10
        TATASTEEL,Tata Steel Limited,EQ,01-JAN-2000,1,1,INE081A01020,1
        RELIANCE,Reliance Industries Limited,EQ,01-JAN-2000,10,1,INE002A01018,10
        """
        let stocks = StockList.parse(csv)
        XCTAssertEqual(stocks.count, 3)
        XCTAssertEqual(stocks[0].isin, "INE092A01019")
        XCTAssertEqual(StockList.search("tata", in: stocks).map(\.symbol), ["TATACHEM", "TATASTEEL"])
        XCTAssertEqual(StockList.search("industries", in: stocks).first?.symbol, "RELIANCE")
    }

    func testParseYahooChart() throws {
        let json = #"{"chart":{"result":[{"meta":{"regularMarketPrice":1382.6,"chartPreviousClose":1396.2,"regularMarketTime":1795773550}}]}}"#
        let q = try PriceService.parseChart(Data(json.utf8), symbol: "RELIANCE")
        XCTAssertEqual(q.price, 1382.6)
        XCTAssertEqual(q.changePercent!, -0.974, accuracy: 0.001)
    }
}
