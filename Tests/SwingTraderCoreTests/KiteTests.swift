import XCTest
@testable import SwingTraderCore

final class KiteTests: XCTestCase {
    func decode<T: Decodable>(_ t: T.Type, _ json: String) throws -> T {
        try KiteClient.decode(T.self, from: Data(json.utf8), httpStatus: 200)
    }

    let holdingsJSON = """
    {"status":"success","data":[
     {"tradingsymbol":"HAL","exchange":"NSE","isin":"INE066F01020","product":"CNC","quantity":4,"t1_quantity":2,
      "average_price":5074,"last_price":5100,"close_price":4909.6,"pnl":156,"day_change_percentage":3.88},
     {"tradingsymbol":"ITC","exchange":"NSE","quantity":100,"t1_quantity":0,"average_price":400.5,"last_price":410}
    ]}
    """
    let positionsJSON = """
    {"status":"success","data":{"net":[
     {"tradingsymbol":"TATACHEM","exchange":"NSE","product":"CNC","quantity":50,"average_price":660,"last_price":662,
      "overnight_quantity":0,"day_buy_quantity":50,"day_buy_price":660,"day_sell_quantity":0,"day_sell_price":0},
     {"tradingsymbol":"ITC","exchange":"NSE","product":"CNC","quantity":-100,"average_price":0,"last_price":410,
      "overnight_quantity":0,"day_buy_quantity":0,"day_buy_price":0,"day_sell_quantity":100,"day_sell_price":409.5},
     {"tradingsymbol":"SBIN","exchange":"NSE","product":"MIS","quantity":10,"average_price":800,"last_price":801,
      "day_buy_quantity":10,"day_buy_price":800,"day_sell_quantity":0}
    ],"day":[]}}
    """
    let gttJSON = """
    {"status":"success","data":[
     {"id":1,"type":"two-leg","status":"active","condition":{"exchange":"NSE","tradingsymbol":"HAL","trigger_values":[5600,4880],"last_price":5100},
      "orders":[{"transaction_type":"SELL","quantity":6,"price":4875}]},
     {"id":2,"type":"single","status":"active","condition":{"exchange":"NSE","tradingsymbol":"TATACHEM","trigger_values":[640],"last_price":662},
      "orders":[{"transaction_type":"SELL","quantity":50,"price":638}]},
     {"id":3,"type":"single","status":"triggered","condition":{"exchange":"NSE","tradingsymbol":"ITC","trigger_values":[390],"last_price":410},
      "orders":[{"transaction_type":"SELL","quantity":100,"price":389}]}
    ]}
    """

    func testParseAndLots() throws {
        let h = try decode([KiteHolding].self, holdingsJSON)
        let p = try decode(KitePositions.self, positionsJSON)
        XCTAssertEqual(h[0].totalQuantity, 6)
        let lots = KiteSync.lots(holdings: h, positions: p.net)
        XCTAssertEqual(lots["HAL"]?.quantity, 6)
        XCTAssertEqual(lots["TATACHEM"]?.quantity, 50)          // bought today, not yet in holdings
        XCTAssertEqual(lots["ITC"]?.quantity, 0)                // sold today
        XCTAssertEqual(lots["ITC"]?.soldTodayPrice, 409.5)
        XCTAssertNil(lots["SBIN"])                              // intraday ignored
    }

    func testGTTPlans() throws {
        let plans = KiteSync.stopsAndTargets(from: try decode([KiteGTT].self, gttJSON))
        XCTAssertEqual(plans["HAL"]?.stopLoss, 4880)
        XCTAssertEqual(plans["HAL"]?.target, 5600)
        XCTAssertEqual(plans["TATACHEM"]?.stopLoss, 640)
        XCTAssertNil(plans["TATACHEM"]?.target ?? nil)
        XCTAssertNil(plans["ITC"])
    }

    func testApplySync() throws {
        let h = try decode([KiteHolding].self, holdingsJSON)
        let p = try decode(KitePositions.self, positionsJSON)
        let g = try decode([KiteGTT].self, gttJSON)
        let lots = KiteSync.lots(holdings: h, positions: p.net)
        let trades = [
            Trade(symbol: "HAL", buyPrice: 5000, stopLoss: 4800, target: 5500, quantity: 3),       // manual, now in Kite
            Trade(symbol: "ITC", buyPrice: 400.5, stopLoss: 390, target: 450, quantity: 100, kiteLinked: true),
            Trade(symbol: "INFY", buyPrice: 1500, stopLoss: 1450, target: 1600, quantity: 10),     // planned, not bought
        ]
        let r = KiteSync.apply(trades: trades, lots: lots, gtts: g, quotes: [:], autoAdd: true,
                               ignored: [], name: { $0 + " Ltd" })
        let hal = r.trades.first { $0.symbol == "HAL" }!
        XCTAssertEqual(hal.quantity, 6); XCTAssertEqual(hal.buyPrice, 5074)
        XCTAssertEqual(hal.stopLoss, 4880); XCTAssertEqual(hal.target, 5600); XCTAssertTrue(hal.kiteLinked)
        let itc = r.trades.first { $0.symbol == "ITC" }!
        XCTAssertEqual(itc.status, .closed); XCTAssertEqual(itc.sellPrice, 409.5)
        XCTAssertEqual(r.trades.first { $0.symbol == "INFY" }?.status, .active)
        let tc = r.trades.first { $0.symbol == "TATACHEM" }!
        XCTAssertEqual(tc.quantity, 50); XCTAssertEqual(tc.stopLoss, 640); XCTAssertFalse(tc.hasTarget)
        XCTAssertEqual(tc.name, "TATACHEM Ltd")
        XCTAssertEqual(Set(r.added), ["TATACHEM"]); XCTAssertEqual(r.closed, ["ITC"])

        let ignoring = KiteSync.apply(trades: [], lots: lots, gtts: g, quotes: [:], autoAdd: true,
                                      ignored: ["HAL"], name: { $0 })
        XCTAssertEqual(ignoring.added, ["TATACHEM"])
    }

    func testTokenErrorAndExpiry() throws {
        let err = #"{"status":"error","message":"Incorrect api_key or access_token.","error_type":"TokenException","data":null}"#
        XCTAssertThrowsError(try KiteClient.decode([KiteHolding].self, from: Data(err.utf8), httpStatus: 403)) {
            XCTAssertEqual($0 as? KiteError, .tokenExpired("Incorrect api_key or access_token."))
        }
        // 27 Nov 2026 22:00 IST login → expires 28 Nov 06:00 IST
        let login = ISO8601DateFormatter().date(from: "2026-11-27T16:30:00Z")!
        XCTAssertEqual(KiteSession.expiry(forLoginAt: login), ISO8601DateFormatter().date(from: "2026-11-28T00:30:00Z")!)
        // 03:00 IST login → same day 06:00 IST
        let early = ISO8601DateFormatter().date(from: "2026-11-27T21:30:00Z")!
        XCTAssertEqual(KiteSession.expiry(forLoginAt: early), ISO8601DateFormatter().date(from: "2026-11-28T00:30:00Z")!)
    }

    func testLoginHelpers() {
        XCTAssertEqual(KiteClient.requestToken(from: URL(string: "http://127.0.0.1/swingtrader?action=login&status=success&request_token=abc123")!), "abc123")
        XCTAssertNil(KiteClient.requestToken(from: URL(string: "http://127.0.0.1/swingtrader?status=cancelled&request_token=x")!))
        XCTAssertEqual(KiteClient.checksum(apiKey: "a", requestToken: "b", apiSecret: "c"),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad") // sha256("abc")
    }

    /// Shape of Kite's real POST /session/token reply (login_time is text, not a number).
    func testSessionReplyDecodes() throws {
        let json = """
        {"status":"success","data":{"user_type":"individual","email":"x@example.com","user_name":"Test User",
         "user_shortname":"Test","broker":"ZERODHA","exchanges":["NSE","BSE"],"products":["CNC","MIS"],
         "order_types":["MARKET","LIMIT"],"avatar_url":null,"user_id":"AB1234","api_key":"k",
         "access_token":"tok123","public_token":"pub","refresh_token":"","enctoken":"enc",
         "login_time":"2026-11-27 22:30:00","meta":{"demat_consent":"consent"}}}
        """
        let now = Date()
        let s = try KiteClient.session(from: Data(json.utf8), httpStatus: 200, now: now)
        XCTAssertEqual(s.accessToken, "tok123")
        XCTAssertEqual(s.userId, "AB1234")
        XCTAssertEqual(s.userName, "Test User")
        XCTAssertEqual(s.loginTime, now)
        XCTAssertTrue(s.isValid(now: now))

        let bad = #"{"status":"error","message":"Invalid `checksum`.","error_type":"TokenException","data":null}"#
        XCTAssertThrowsError(try KiteClient.session(from: Data(bad.utf8), httpStatus: 403)) {
            XCTAssertEqual($0 as? KiteError, .tokenExpired("Invalid `checksum`."))
        }
    }

    func testOldSaveFileStillDecodes() throws {
        let json = #"{"capital":40000,"maxActiveTrades":5,"refreshSeconds":60,"riskPercent":3}"#
        let s = try JSONDecoder().decode(AccountSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.capital, 40000); XCTAssertTrue(s.kiteAutoAdd); XCTAssertEqual(s.kiteAPIKey, "")
    }
}
