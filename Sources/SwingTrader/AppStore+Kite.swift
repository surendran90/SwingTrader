import Foundation
import SwingTraderCore

/// Kite Connect login + portfolio sync.
extension AppStore {
    private static let secretAccount = "api_secret"
    private static let sessionAccount = "session"
    /// Automatic re-sync interval while logged in.
    static let kiteAutoSyncInterval: TimeInterval = 5 * 60

    var kiteConfigured: Bool { !settings.kiteAPIKey.trimmingCharacters(in: .whitespaces).isEmpty && kiteSecretSaved }
    var kiteLoggedIn: Bool { kiteSession?.isValid() ?? false }
    var kiteIgnoredSet: Set<String> { Set(settings.kiteIgnored) }

    func loadKiteState() {
        kiteSecretSaved = Keychain.get(Self.secretAccount) != nil
        if let data = Keychain.get(Self.sessionAccount),
           let s = try? JSONDecoder().decode(KiteSession.self, from: data) {
            if s.isValid() { kiteSession = s } else { Keychain.set(nil, for: Self.sessionAccount) }
        }
    }

    func saveKiteSecret(_ secret: String) {
        let s = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        Keychain.setString(s, for: Self.secretAccount)
        kiteSecretSaved = true
    }

    func forgetKiteCredentials() {
        Keychain.setString(nil, for: Self.secretAccount)
        kiteSecretSaved = false
        Task { await kiteLogout() }
    }

    /// Called with the request_token from the login redirect.
    func completeKiteLogin(requestToken: String) async throws {
        guard let secret = Keychain.string(Self.secretAccount), !settings.kiteAPIKey.isEmpty else { throw KiteError.notConfigured }
        let client = KiteClient(apiKey: settings.kiteAPIKey.trimmingCharacters(in: .whitespaces))
        let session = try await client.createSession(requestToken: requestToken, apiSecret: secret)
        Keychain.set(try? JSONEncoder().encode(session), for: Self.sessionAccount)
        kiteSession = session
        kiteMessage = "Logged in as \(session.userName ?? session.userId)"
        await syncKite()
    }

    func kiteLogout() async {
        if let s = kiteSession {
            await KiteClient(apiKey: settings.kiteAPIKey, accessToken: s.accessToken).invalidateSession()
        }
        endKiteSession(message: "Logged out of Kite")
    }

    private func endKiteSession(message: String) {
        Keychain.set(nil, for: Self.sessionAccount)
        kiteSession = nil
        kiteMessage = message
    }

    func syncKiteIfDue() async {
        guard kiteLoggedIn, !kiteSyncing else {
            if kiteSession != nil, !kiteLoggedIn { endKiteSession(message: "Kite session expired — log in again") }
            return
        }
        if let last = kiteLastSync, Date().timeIntervalSince(last) < Self.kiteAutoSyncInterval { return }
        await syncKite()
    }

    /// Pulls funds, holdings, positions and GTTs, then updates trades (and capital if enabled).
    func syncKite() async {
        guard let session = kiteSession, session.isValid() else {
            endKiteSession(message: "Kite session expired — log in again")
            return
        }
        guard !kiteSyncing else { return }
        kiteSyncing = true
        defer { kiteSyncing = false }
        let client = KiteClient(apiKey: settings.kiteAPIKey.trimmingCharacters(in: .whitespaces),
                                accessToken: session.accessToken)
        do {
            async let h = client.holdings()
            async let p = client.positions()
            async let m = client.margins()
            async let g = try? client.gtts()   // GTTs are optional for sync
            let (holdings, positions, margins, gtts) = try await (h, p, m, g)
            kiteHoldings = holdings.sorted { $0.tradingsymbol < $1.tradingsymbol }
            kitePositions = positions.net
            kiteMargins = margins

            let lots = KiteSync.lots(holdings: holdings, positions: positions.net)
            let result = KiteSync.apply(
                trades: trades, lots: lots, gtts: gtts ?? [],
                quotes: quotes.mapValues(\.price), autoAdd: settings.kiteAutoAdd, ignored: kiteIgnoredSet,
                name: { [stocks] sym in stocks.first { $0.symbol == sym }?.name ?? "" })
            if result.trades != trades { trades = result.trades }

            // Kite's last price fills in until Yahoo CMP arrives.
            for lot in lots.values where quotes[lot.symbol] == nil && lot.lastPrice > 0 {
                quotes[lot.symbol] = Quote(price: lot.lastPrice)
            }
            if settings.capitalFromKite, let net = margins.equity?.net {
                let invested = trades.filter { $0.status == .active && $0.kiteLinked }.reduce(0) { $0 + $1.marginUsed }
                let cap = ((net + invested) * 100).rounded() / 100
                if cap != settings.capital { settings.capital = cap }
            }
            kiteLastSync = Date()
            kiteMessage = "Kite sync: " + result.summary
            save()
            if !result.added.isEmpty { await refresh(symbols: result.added) }
        } catch KiteError.tokenExpired {
            endKiteSession(message: "Kite session expired — log in again")
        } catch {
            kiteMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func setKiteIgnored(_ symbol: String, _ ignored: Bool) {
        if ignored {
            if !settings.kiteIgnored.contains(symbol) { settings.kiteIgnored.append(symbol) }
        } else {
            settings.kiteIgnored.removeAll { $0 == symbol }
            Task { await syncKite() }
        }
    }
}
