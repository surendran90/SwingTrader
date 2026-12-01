import Foundation
import Observation
import SwingTraderCore

/// App state: settings + trades (persisted as JSON), live quotes, NSE stock list.
@Observable @MainActor
final class AppStore {
    var settings = AccountSettings() { didSet { save(); if oldValue.refreshSeconds != settings.refreshSeconds { startAutoRefresh() } } }
    var trades: [Trade] = [] { didSet { save() } }
    var quotes: [String: Quote] = [:]
    var stocks: [NSEStock] = []
    var lastRefresh: Date?
    var isRefreshing = false
    var priceError: String?
    var stockListInfo = ""

    // Kite (Zerodha)
    var kiteSession: KiteSession?
    var kiteSecretSaved = false
    var kiteHoldings: [KiteHolding] = []
    var kitePositions: [KitePosition] = []
    var kiteMargins: KiteMargins?
    var kiteLastSync: Date?
    var kiteSyncing = false
    var kiteMessage: String?

    // Notes
    private(set) var notes: [IdeaNote] = []
    var noteDraft = ""
    private(set) var notesError: String?

    @ObservationIgnored private var loading = true
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    private struct SaveFile: Codable {
        var settings: AccountSettings
        var trades: [Trade]
        var quotes: [String: Quote]?
    }

    static let supportDir: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SwingTrader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    private var dataURL: URL { Self.supportDir.appendingPathComponent("trades.json") }
    private var notesURL: URL { Self.supportDir.appendingPathComponent("notes.json") }
    private var stockCacheURL: URL { Self.supportDir.appendingPathComponent("EQUITY_L.csv") }

    init() {
        load()
        loading = false
        notes = NotesFile.load(from: notesURL)
        loadStockList()
        loadKiteState()
        startAutoRefresh()
    }

    // MARK: Derived

    var summary: PortfolioSummary { PortfolioSummary(settings: settings, trades: trades, quotes: quotes) }

    func cmp(_ symbol: String) -> Double? { quotes[symbol]?.price }

    /// Capital not tied up in active trades (optionally excluding one trade being edited).
    func availableCapital(excluding id: UUID? = nil) -> Double {
        settings.capital - trades.filter { $0.status == .active && $0.id != id }.reduce(0) { $0 + $1.marginUsed }
    }

    func stock(_ symbol: String) -> NSEStock? { stocks.first { $0.symbol == symbol } }

    // MARK: Trades

    func upsert(_ trade: Trade) {
        if let i = trades.firstIndex(where: { $0.id == trade.id }) { trades[i] = trade } else { trades.append(trade) }
        if quotes[trade.symbol] == nil { Task { await refresh(symbols: [trade.symbol]) } }
    }

    /// Deleting an active Kite-linked trade also stops Kite sync from re-importing that stock.
    func delete(_ ids: Set<UUID>) {
        let linked = trades.filter { ids.contains($0.id) && $0.kiteLinked && $0.status == .active }.map(\.symbol)
        for sym in linked where !settings.kiteIgnored.contains(sym) { settings.kiteIgnored.append(sym) }
        trades.removeAll { ids.contains($0.id) }
    }

    // MARK: Notes

    func addNote() {
        let text = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        notes.insert(IdeaNote(text: text), at: 0)
        noteDraft = ""
        saveNotes()
    }

    func updateNote(_ id: UUID, text: String) {
        guard let i = notes.firstIndex(where: { $0.id == id }), notes[i].text != text else { return }
        notes[i].text = text
        saveNotes()
    }

    func deleteNote(_ id: UUID) {
        notes.removeAll { $0.id == id }
        saveNotes()
    }

    func restoreNote(_ note: IdeaNote) {
        notes.append(note)
        notes.sort { $0.created > $1.created }
        saveNotes()
    }

    private func saveNotes() {
        do { try NotesFile.save(notes, to: notesURL); notesError = nil }
        catch { notesError = "Couldn't save notes: \(error.localizedDescription)" }
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: dataURL) else { return }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        if let file = try? dec.decode(SaveFile.self, from: data) {
            settings = file.settings
            trades = file.trades
            quotes = file.quotes ?? [:]
        }
    }

    func save() {
        guard !loading else { return }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(SaveFile(settings: settings, trades: trades, quotes: quotes)) {
            try? data.write(to: dataURL, options: .atomic)
        }
    }

    // MARK: Prices

    func startAutoRefresh() {
        refreshTask?.cancel()
        let secs = settings.refreshSeconds
        refreshTask = Task { [weak self] in
            await self?.syncKiteIfDue()
            await self?.refresh()
            guard secs > 0 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(secs))
                if Task.isCancelled { break }
                await self?.refresh()
                await self?.syncKiteIfDue()
            }
        }
    }

    /// Refreshes CMP for all active trades (or the given symbols).
    func refresh(symbols: [String]? = nil) async {
        let list = symbols ?? Array(Set(trades.filter { $0.status == .active }.map(\.symbol)))
        guard !list.isEmpty else { return }
        isRefreshing = true
        let (fresh, failed) = await PriceService.fetchAll(list)
        quotes.merge(fresh) { $1 }
        if symbols == nil || !fresh.isEmpty { lastRefresh = Date() }
        priceError = failed.isEmpty ? nil : "Couldn't fetch: " + failed.joined(separator: ", ")
        isRefreshing = false
        save()
    }

    func quote(for symbol: String) async -> Quote? {
        if let q = try? await PriceService.fetch(symbol) {
            quotes[symbol] = q
            return q
        }
        return quotes[symbol]
    }

    // MARK: NSE stock list

    private func loadStockList() {
        let fm = FileManager.default
        if let s = try? String(contentsOf: stockCacheURL, encoding: .utf8) {
            stocks = StockList.parse(s)
        } else if let url = Bundle.main.url(forResource: "EQUITY_L", withExtension: "csv"),
                  let s = try? String(contentsOf: url, encoding: .utf8) {
            stocks = StockList.parse(s)
        }
        let modified = (try? fm.attributesOfItem(atPath: stockCacheURL.path)[.modificationDate]) as? Date
        updateStockInfo(date: modified)
        if stocks.isEmpty || modified == nil || Date().timeIntervalSince(modified!) > 7 * 86400 {
            Task { await updateStockList() }
        }
    }

    func updateStockList() async {
        do {
            let csv = try await PriceService.downloadStockList()
            let parsed = StockList.parse(csv)
            guard parsed.count > 500 else { return }
            try? csv.write(to: stockCacheURL, atomically: true, encoding: .utf8)
            stocks = parsed
            updateStockInfo(date: Date())
        } catch {
            if stocks.isEmpty { stockListInfo = "NSE list unavailable (offline?)" }
        }
    }

    private func updateStockInfo(date: Date?) {
        stockListInfo = "\(stocks.count) NSE stocks" + (date.map { " · updated " + $0.formatted(date: .abbreviated, time: .omitted) } ?? "")
    }
}
