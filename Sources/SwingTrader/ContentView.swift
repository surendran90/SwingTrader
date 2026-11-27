import SwiftUI
import SwingTraderCore

enum TradeFilter: String, CaseIterable, Identifiable {
    case active = "Active", closed = "Closed", all = "All", kite = "Kite"
    var id: String { rawValue }
}

struct EditorRequest: Identifiable {
    let id = UUID()
    var trade: Trade?
}

struct ContentView: View {
    @Environment(AppStore.self) private var store
    @State private var filter: TradeFilter = .active
    @State private var selection = Set<UUID>()
    @State private var editor: EditorRequest?
    @State private var closing: Trade?
    @State private var showSettings = false
    @State private var confirmDelete = false
    @State private var showKiteLogin = false

    private var rows: [Trade] {
        store.trades
            .filter {
                switch filter {
                case .active: $0.status == .active
                case .closed: $0.status == .closed
                case .all: true
                case .kite: false
                }
            }
            .sorted { $0.entryDate > $1.entryDate }
    }

    var body: some View {
        VStack(spacing: 0) {
            SummaryHeader(showSettings: $showSettings)
                .padding()
            Divider()
            HStack {
                Picker("", selection: $filter) {
                    ForEach(TradeFilter.allCases) { f in Text(f.rawValue).tag(f) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 340)
                Spacer()
                statusLine
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            if filter == .kite {
                KitePortfolioView(showLogin: $showKiteLogin, showSettings: $showSettings)
            } else {
                tradeTable
            }
        }
        .toolbar {
            ToolbarItemGroup {
                KiteToolbarButton(showLogin: $showKiteLogin, showSettings: $showSettings)
                Button { showSettings = true } label: { Label("Capital", systemImage: "indianrupeesign.circle").labelStyle(.titleAndIcon) }
                    .help("Capital & risk settings")
                Button { editor = EditorRequest(trade: nil) } label: { Label("New Trade", systemImage: "plus").labelStyle(.titleAndIcon) }
                    .keyboardShortcut("n", modifiers: .command)
                    .help("New trade (⌘N)")
            }
        }
        .sheet(item: $editor) { req in TradeEditorView(original: req.trade) }
        .sheet(item: $closing) { t in CloseTradeView(trade: t) }
        .sheet(isPresented: $showSettings) {
            VStack(alignment: .leading) {
                AccountSettingsView()
                HStack { Spacer(); Button("Done") { showSettings = false }.keyboardShortcut(.defaultAction) }
            }
            .padding(20)
            .frame(width: 520, height: 640)
        }
        .sheet(isPresented: $showKiteLogin) { KiteLoginSheet() }
        .confirmationDialog("Delete \(selection.count) trade(s)?", isPresented: $confirmDelete) {
            if store.trades.contains(where: { selection.contains($0.id) && $0.kiteLinked && $0.status == .active }) {
                Text("Kite-synced stocks will be ignored by future Kite syncs (undo in Settings).")
            }
            Button("Delete", role: .destructive) { store.delete(selection); selection = [] }
        }
    }

    private var statusLine: some View {
        HStack(spacing: 10) {
            if let err = store.priceError {
                Label(err, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).lineLimit(1)
            }
            if let t = store.lastRefresh {
                Text("CMP updated \(t.formatted(date: .omitted, time: .shortened))")
            }
            if store.isRefreshing {
                ProgressView().controlSize(.mini)
            } else {
                Button { Task { await store.refresh() } } label: {
                    Label("Refresh CMP", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Fetch live prices now (⌘R). Prices also auto-refresh every \(store.settings.refreshSeconds)s.")
            }
            Text(store.stockListInfo)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var tradeTable: some View {
        Table(rows, selection: $selection) {
            Group {
            TableColumn("Script") { (t: Trade) in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(t.symbol).fontWeight(.semibold)
                        if t.kiteLinked {
                            Text("KITE").font(.system(size: 9, weight: .bold)).padding(.horizontal, 4).padding(.vertical, 1)
                                .background(Color.orange.opacity(0.18), in: Capsule()).foregroundStyle(.orange)
                                .help("Qty & buy price synced from Zerodha Kite")
                        }
                    }
                    Text(t.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .width(min: 140, ideal: 190)
            TableColumn("CMP") { (t: Trade) in CMPCell(trade: t, quote: store.quotes[t.symbol]) }.width(min: 90, ideal: 110)
            TableColumn("Buy") { (t: Trade) in Text(Fmt.price(t.buyPrice)).monospacedDigit() }.width(min: 70, ideal: 80)
            TableColumn("Stop Loss") { (t: Trade) in
                if t.hasStopLoss {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(Fmt.price(t.stopLoss)).monospacedDigit()
                        Text("\(Fmt.price(t.slPoints)) pts").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Set SL").foregroundStyle(.orange)
                }
            }
            .width(min: 80, ideal: 90)
            TableColumn("Target") { (t: Trade) in Text(t.hasTarget ? Fmt.price(t.target) : "—").monospacedDigit() }.width(min: 70, ideal: 80)
            TableColumn("Qty") { (t: Trade) in Text(Fmt.int(t.quantity)).monospacedDigit() }.width(min: 50, ideal: 60)
            }
            Group {
            TableColumn("Margin") { (t: Trade) in Text(Fmt.inr(t.marginUsed)).monospacedDigit() }.width(min: 90, ideal: 110)
            TableColumn("Net P/L") { (t: Trade) in
                let pl = t.netPL(cmp: store.cmp(t.symbol))
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Fmt.inr(pl, sign: true)).monospacedDigit().foregroundStyle(Color.pl(pl))
                    Text(Fmt.pct(t.plPercent(cmp: store.cmp(t.symbol)))).font(.caption).foregroundStyle(Color.pl(pl))
                }
            }
            .width(min: 90, ideal: 110)
            TableColumn("Max Loss") { (t: Trade) in
                Text(t.hasStopLoss ? Fmt.inr(t.maxLoss) : "—").monospacedDigit().foregroundStyle(Color.pl(t.maxLoss))
            }
                .width(min: 80, ideal: 95)
            TableColumn("Max Profit") { (t: Trade) in Text(Fmt.inr(t.maxProfit)).monospacedDigit().foregroundStyle(.green) }
                .width(min: 80, ideal: 95)
            TableColumn("R:R") { (t: Trade) in Text(Fmt.ratio(t.plannedRR)).monospacedDigit() }.width(min: 60, ideal: 70)
            TableColumn("Status") { (t: Trade) in StatusBadge(trade: t, cmp: store.cmp(t.symbol)) }.width(min: 70, ideal: 90)
            }
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if ids.count == 1, let t = store.trades.first(where: { $0.id == ids.first }) {
                Button("Edit…") { editor = EditorRequest(trade: t) }
                if t.status == .active { Button("Close Trade (Exit)…") { closing = t } }
                else { Button("Reopen") { var r = t; r.sellPrice = nil; r.exitDate = nil; store.upsert(r) } }
                Divider()
            }
            if !ids.isEmpty {
                Button("Delete", role: .destructive) { selection = ids; confirmDelete = true }
            }
        } primaryAction: { ids in
            if let id = ids.first, let t = store.trades.first(where: { $0.id == id }) { editor = EditorRequest(trade: t) }
        }
        .onDeleteCommand { if !selection.isEmpty { confirmDelete = true } }
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView {
                    Label(filter == .closed ? "No closed trades" : "No trades yet", systemImage: "chart.line.uptrend.xyaxis")
                } description: {
                    Text("Click + to plan a trade: pick an NSE script, enter buy price & stop loss, and get the proposed quantity.")
                } actions: {
                    Button("New Trade") { editor = EditorRequest(trade: nil) }
                }
            }
        }
    }
}

/// Table cells must not read @Environment(AppStore.self): NSTableView can build rows without it (crash).
struct CMPCell: View {
    let trade: Trade
    let quote: Quote?
    var body: some View {
        if trade.status == .closed {
            VStack(alignment: .trailing, spacing: 1) {
                Text(Fmt.price(trade.sellPrice)).monospacedDigit()
                Text("sold").font(.caption).foregroundStyle(.secondary)
            }
        } else if let q = quote {
            VStack(alignment: .trailing, spacing: 1) {
                Text(Fmt.price(q.price)).monospacedDigit().fontWeight(.medium)
                Text(Fmt.pct(q.changePercent)).font(.caption).foregroundStyle(Color.pl(q.changePercent))
            }
        } else {
            Text("…").foregroundStyle(.secondary)
        }
    }
}

struct StatusBadge: View {
    let trade: Trade
    let cmp: Double?
    var body: some View {
        let (text, color): (String, Color) = {
            switch trade.alert(cmp: cmp) {
            case .stopLossHit: return ("SL HIT", .red)
            case .targetHit: return ("TARGET", .green)
            case nil: break
            }
            switch trade.result {
            case .win: return ("WIN", .green)
            case .loss: return ("LOSS", .red)
            case .breakeven: return ("BE", .gray)
            case nil: return ("ACTIVE", .blue)
            }
        }()
        Text(text)
            .font(.caption.bold())
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}

// MARK: - Summary

struct SummaryHeader: View {
    @Environment(AppStore.self) private var store
    @Binding var showSettings: Bool

    var body: some View {
        let s = store.summary
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Swing Trade — Equity").font(.title2.bold())
                Spacer()
                Button { showSettings = true } label: {
                    Text("Capital \(Fmt.inr(s.capital)) · Risk \(Fmt.pct(store.settings.riskPercent, sign: false))/trade")
                }
                .buttonStyle(.link)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 7), spacing: 10) {
                StatCard("Risk / Trade", Fmt.inr(s.riskPerTrade))
                StatCard("Active Trades", "\(s.activeTrades) / \(store.settings.maxActiveTrades)",
                         detail: "\(s.remainingSlots) slot(s) left")
                StatCard("Margin Used", Fmt.inr(s.marginUsed))
                StatCard("Capital Avail.", Fmt.inr(s.capitalAvailable), color: s.capitalAvailable < 0 ? .red : nil)
                StatCard("Unrealized P/L", Fmt.inr(s.unrealizedPL, sign: true), color: .pl(s.unrealizedPL))
                StatCard("Max Risk", Fmt.inr(s.maxRisk), color: .red,
                         detail: s.tradesWithoutStopLoss > 0 ? "\(s.tradesWithoutStopLoss) trade(s) without SL" : "if all SL hit")
                StatCard("Max Profit", Fmt.inr(s.maxProfit), color: .green, detail: "if all targets hit")
                StatCard("Net P/L (Booked)", Fmt.inr(s.realizedPL, sign: true), color: .pl(s.realizedPL))
                StatCard("Wins", "\(s.wins)", color: .green)
                StatCard("Losses", "\(s.losses)", color: .red)
                StatCard("Win Rate", Fmt.pct(s.winRate, sign: false))
                StatCard("Avg Win : Loss", s.avgWinLossRatio > 0 ? String(format: "%.2f", s.avgWinLossRatio) : "—")
            }
        }
    }
}

struct StatCard: View {
    let title: String, value: String
    var color: Color?
    var detail: String?
    init(_ title: String, _ value: String, color: Color? = nil, detail: String? = nil) {
        self.title = title; self.value = value; self.color = color; self.detail = detail
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit().foregroundStyle(color ?? .primary)
                .lineLimit(1).minimumScaleFactor(0.7)
            if let detail { Text(detail).font(.caption2).foregroundStyle(.tertiary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Settings

struct AccountSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section("Account") {
                TextField("Capital (Funds) ₹", value: $store.settings.capital, format: .number)
                    .disabled(store.settings.capitalFromKite)
                if store.settings.capitalFromKite {
                    Text("Synced from Kite: available funds + cost of Kite-linked trades.").font(.caption).foregroundStyle(.secondary)
                }
                TextField("Max risk % per trade", value: $store.settings.riskPercent, format: .number)
                LabeledContent("Risk per trade", value: Fmt.inr(store.settings.riskPerTrade))
                Stepper("Max active trades: \(store.settings.maxActiveTrades)",
                        value: $store.settings.maxActiveTrades, in: 1...50)
            }
            Section("Live prices") {
                Picker("Auto-refresh CMP", selection: $store.settings.refreshSeconds) {
                    Text("Off").tag(0)
                    Text("Every 30 s").tag(30)
                    Text("Every 1 min").tag(60)
                    Text("Every 5 min").tag(300)
                }
                LabeledContent("Stock list", value: store.stockListInfo)
                Button("Update NSE stock list now") { Task { await store.updateStockList() } }
            }
            KiteSettingsSection()
        }
        .formStyle(.grouped)
    }
}
