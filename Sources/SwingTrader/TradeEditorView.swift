import SwiftUI
import SwingTraderCore

enum SLMode: String, CaseIterable, Identifiable { case price = "Price", points = "Points", percent = "%"; var id: String { rawValue } }
enum TargetMode: String, CaseIterable, Identifiable { case price = "Price", rr = "R multiple"; var id: String { rawValue } }

struct TradeEditorView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let original: Trade?

    @State private var stock: NSEStock?
    @State private var cmp: Double?
    @State private var buyText = ""
    @State private var slText = ""
    @State private var slMode: SLMode = .price
    @State private var targetText = ""
    @State private var targetMode: TargetMode = .price
    @State private var qtyText = ""
    @State private var entryDate = Date()
    @State private var sellText = ""
    @State private var exitDate = Date()
    @State private var notes = ""
    @State private var loadingCMP = false

    // MARK: Parsed values

    private var buy: Double? { Fmt.parse(buyText) }
    private var stopLoss: Double? {
        guard let v = Fmt.parse(slText) else { return nil }
        switch slMode {
        case .price: return v
        case .points: return buy.map { $0 - v }
        case .percent: return buy.map { $0 * (1 - v / 100) }
        }
    }
    private var target: Double? {
        guard let v = Fmt.parse(targetText) else { return nil }
        switch targetMode {
        case .price: return v
        case .rr:
            guard let buy, let sl = stopLoss, sl < buy else { return nil }
            return buy + v * (buy - sl)
        }
    }
    private var availableCapital: Double { store.availableCapital(excluding: original?.id) }
    private var plan: PositionPlan? {
        guard let buy, let stopLoss else { return nil }
        return PositionPlan.make(buy: buy, stopLoss: stopLoss, target: target,
                                 riskPerTrade: store.settings.riskPerTrade, availableCapital: availableCapital)
    }
    private var qty: Int? { Int(qtyText.replacingOccurrences(of: ",", with: "")) ?? plan?.proposedQty }
    private var sell: Double? { Fmt.parse(sellText) }

    private var draft: Trade? {
        // Editing allows a trailed SL above the buy price.
        guard let stock, let buy, buy > 0, let stopLoss, stopLoss > 0, stopLoss < buy || original != nil,
              let target, target > buy, let qty, qty > 0 else { return nil }
        return Trade(id: original?.id ?? UUID(), symbol: stock.symbol, name: stock.name, buyPrice: buy,
                     stopLoss: stopLoss, target: target, quantity: qty,
                     sellPrice: (sell ?? 0) > 0 ? sell : nil, entryDate: entryDate,
                     exitDate: (sell ?? 0) > 0 ? exitDate : nil, notes: notes,
                     kiteLinked: original?.kiteLinked ?? false)
    }

    private var validationMessage: String? {
        if stock == nil { return "Choose a script" }
        guard let buy, buy > 0 else { return "Enter buy price" }
        guard let sl = stopLoss else { return "Enter stop loss" }
        if sl >= buy, original == nil { return "Stop loss must be below buy price" }
        if sl <= 0 { return "Stop loss must be above 0" }
        guard let t = target else { return "Enter target" }
        if t <= buy { return "Target must be above buy price" }
        if (qty ?? 0) <= 0 { return "Quantity is 0 — risk or capital too small for this SL" }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                inputs.frame(width: 440)
                Divider()
                PlanPanel(plan: plan, buy: buy ?? 0, draft: draft, qty: qty, cmp: cmp, settings: store.settings,
                          availableCapital: availableCapital)
                    .frame(width: 330)
            }
            .frame(height: 540)
            Divider()
            HStack {
                if let msg = validationMessage {
                    Label(msg, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                } else if let t = draft, store.summary.remainingSlots == 0, original == nil, t.status == .active {
                    Label("Already at max active trades (\(store.settings.maxActiveTrades))", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).font(.callout)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "Add Trade" : "Save") {
                    if let t = draft { store.upsert(t); dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft == nil)
            }
            .padding()
        }
        .onAppear(perform: loadOriginal)
    }

    private var inputs: some View {
        Form {
            Section("Script") {
                SymbolPicker(selection: $stock) { picked in
                    Task { await fetchCMP(for: picked, fillBuy: true) }
                }
                if let stock {
                    LabeledContent("CMP") {
                        HStack {
                            if loadingCMP { ProgressView().controlSize(.small) }
                            Text(Fmt.price(cmp)).monospacedDigit().fontWeight(.semibold)
                            if let q = store.quotes[stock.symbol] {
                                Text(Fmt.pct(q.changePercent)).foregroundStyle(Color.pl(q.changePercent)).font(.caption)
                            }
                            Button { Task { await fetchCMP(for: stock, fillBuy: false) } } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            Section("Entry") {
                HStack {
                    TextField("Buy price", text: $buyText)
                    Button("Use CMP") { buyText = Fmt.input(cmp) }.disabled(cmp == nil)
                }
                HStack {
                    TextField(slMode == .price ? "Stop loss" : (slMode == .points ? "SL points" : "SL %"), text: $slText)
                    Picker("", selection: $slMode) { ForEach(SLMode.allCases) { Text($0.rawValue).tag($0) } }
                        .labelsHidden().pickerStyle(.segmented).frame(width: 150)
                        .onChange(of: slMode) { old, new in convertSL(from: old, to: new) }
                }
                if slMode != .price, let sl = stopLoss {
                    LabeledContent("Stop loss price", value: Fmt.price(sl))
                }
                HStack {
                    TextField(targetMode == .price ? "Target" : "Target (× risk)", text: $targetText)
                    Picker("", selection: $targetMode) { ForEach(TargetMode.allCases) { Text($0.rawValue).tag($0) } }
                        .labelsHidden().pickerStyle(.segmented).frame(width: 150)
                        .onChange(of: targetMode) { old, new in convertTarget(from: old, to: new) }
                }
                HStack(spacing: 6) {
                    Text("Quick target:").font(.caption).foregroundStyle(.secondary)
                    ForEach([1.5, 2, 3], id: \.self) { r in
                        Button("1:\(r == r.rounded() ? String(Int(r)) : String(r))") {
                            if targetMode == .rr { targetText = Fmt.input(r) }
                            else if let buy, let sl = stopLoss, sl < buy {
                                targetText = Fmt.input(((buy + r * (buy - sl)) * 100).rounded() / 100)
                            }
                        }
                        .controlSize(.small)
                    }
                    if targetMode == .rr, let t = target {
                        Spacer(); Text("= \(Fmt.price(t))").font(.caption).monospacedDigit()
                    }
                }
                HStack {
                    TextField("Qty", text: $qtyText, prompt: Text(plan.map { "\($0.proposedQty) (proposed)" } ?? "Qty"))
                    Button("Use proposed") { qtyText = plan.map { String($0.proposedQty) } ?? "" }.disabled(plan == nil)
                }
                DatePicker("Entry date", selection: $entryDate, displayedComponents: .date)
            }
            Section("Exit (fill when you sell)") {
                TextField("Sell price", text: $sellText)
                if (sell ?? 0) > 0 {
                    DatePicker("Exit date", selection: $exitDate, displayedComponents: .date)
                }
            }
            Section("Notes") {
                TextField("Setup, reason, etc.", text: $notes, axis: .vertical).lineLimit(2...4)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Actions

    private func loadOriginal() {
        guard let t = original else { return }
        stock = store.stock(t.symbol) ?? NSEStock(symbol: t.symbol, name: t.name)
        cmp = store.cmp(t.symbol)
        buyText = Fmt.input(t.buyPrice)
        slText = t.hasStopLoss ? Fmt.input(t.stopLoss) : ""
        targetText = t.hasTarget ? Fmt.input(t.target) : ""
        qtyText = String(t.quantity)
        entryDate = t.entryDate
        sellText = Fmt.input(t.sellPrice)
        exitDate = t.exitDate ?? Date()
        notes = t.notes
    }

    private func fetchCMP(for s: NSEStock, fillBuy: Bool) async {
        loadingCMP = true
        cmp = store.cmp(s.symbol)
        let q = await store.quote(for: s.symbol)
        if stock?.symbol == s.symbol {
            cmp = q?.price
            if fillBuy, buyText.isEmpty, let p = q?.price { buyText = Fmt.input(p) }
        }
        loadingCMP = false
    }

    /// Keep the same stop-loss price when switching input mode.
    private func convertSL(from old: SLMode, to new: SLMode) {
        guard let v = Fmt.parse(slText), let buy, buy > 0 else { return }
        let price: Double = switch old {
        case .price: v
        case .points: buy - v
        case .percent: buy * (1 - v / 100)
        }
        let out: Double = switch new {
        case .price: price
        case .points: buy - price
        case .percent: (buy - price) / buy * 100
        }
        slText = Fmt.input((out * 100).rounded() / 100)
    }

    private func convertTarget(from old: TargetMode, to new: TargetMode) {
        guard let v = Fmt.parse(targetText), let buy, let sl = stopLoss, sl < buy else { return }
        let risk = buy - sl
        let price = old == .price ? v : buy + v * risk
        let out = new == .price ? price : (price - buy) / risk
        targetText = Fmt.input((out * 100).rounded() / 100)
    }
}

// MARK: - Calculation panel

struct PlanPanel: View {
    let plan: PositionPlan?
    let buy: Double
    let draft: Trade?
    let qty: Int?
    let cmp: Double?
    let settings: AccountSettings
    let availableCapital: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Position Sizing").font(.headline)
            VStack(spacing: 6) {
                row("Capital", Fmt.inr(settings.capital))
                row("Risk / trade (\(Fmt.pct(settings.riskPercent, sign: false)))", Fmt.inr(settings.riskPerTrade))
                row("Capital available", Fmt.inr(availableCapital))
            }
            Divider()
            if let plan {
                VStack(spacing: 6) {
                    row("SL points", "\(Fmt.price(plan.slPoints))  (\(Fmt.pct(plan.slPercent, sign: false)))")
                    row("Position size", String(format: "%.2f", plan.positionSize))
                    row("Qty by risk", Fmt.int(plan.riskQty))
                    row("Qty by capital", Fmt.int(plan.affordableQty))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("PROPOSED QTY").font(.caption.bold()).foregroundStyle(.secondary)
                    Text(Fmt.int(plan.proposedQty)).font(.system(size: 34, weight: .bold)).monospacedDigit()
                        .foregroundStyle(.tint)
                    if plan.cappedByCapital {
                        Text("Limited by available capital").font(.caption).foregroundStyle(.orange)
                    }
                }
                .padding(.vertical, 4)
                Divider()
                let q = Double(qty ?? 0)
                VStack(spacing: 6) {
                    row("Qty used", Fmt.int(qty))
                    row("Margin used", Fmt.inr(q * buy))
                    row("Max loss (SL)", Fmt.inr(-q * plan.slPoints), color: .red)
                    row("Max profit (target)", Fmt.inr(plan.rewardPoints.map { q * $0 }), color: .green)
                    row("Risk : Reward", Fmt.ratio(plan.rr))
                    if let d = draft, d.status == .active, let pl = d.unrealizedPL(cmp: cmp) {
                        row("P/L at CMP", Fmt.inr(pl, sign: true), color: .pl(pl))
                    }
                    if let d = draft, let pl = d.realizedPL {
                        row("Booked P/L", Fmt.inr(pl, sign: true), color: .pl(pl))
                    }
                    if let q = qty, q > 0, Double(q) * buy > availableCapital {
                        Text("Margin exceeds available capital").font(.caption).foregroundStyle(.red)
                    }
                }
            } else {
                Text("Enter buy price and a stop loss below it to see the proposed quantity.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Text("Proposed Qty = Risk per trade ÷ (Buy − SL), capped by available capital.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding()
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func row(_ k: String, _ v: String, color: Color? = nil) -> some View {
        HStack {
            Text(k).foregroundStyle(.secondary)
            Spacer()
            Text(v).monospacedDigit().foregroundStyle(color ?? .primary)
        }
        .font(.callout)
    }
}

// MARK: - Symbol picker

struct SymbolPicker: View {
    @Environment(AppStore.self) private var store
    @Binding var selection: NSEStock?
    var onPick: (NSEStock) -> Void
    @State private var query = ""
    @State private var searching = false
    @FocusState private var focused: Bool

    var body: some View {
        if let s = selection, !searching {
            HStack {
                VStack(alignment: .leading) {
                    Text(s.symbol).font(.headline)
                    Text(s.name).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Change") { query = ""; searching = true; focused = true }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                TextField("Search", text: $query, prompt: Text("Search NSE script or company (e.g. TATACHEM, Reliance)"))
                    .labelsHidden()
                    .focused($focused)
                    .onSubmit { if let first = results.first { pick(first) } }
                    .onAppear { focused = true }
                List(results) { s in
                    Button { pick(s) } label: {
                        HStack {
                            Text(s.symbol).fontWeight(.semibold).frame(width: 110, alignment: .leading)
                            Text(s.name).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            if s.series != "EQ" { Text(s.series).font(.caption2).foregroundStyle(.orange) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.bordered)
                .frame(height: 170)
                if store.stocks.isEmpty {
                    Text("Loading NSE stock list…").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var results: [NSEStock] { StockList.search(query, in: store.stocks, limit: 40) }

    private func pick(_ s: NSEStock) {
        selection = s
        searching = false
        onPick(s)
    }
}

// MARK: - Close trade

struct CloseTradeView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let trade: Trade
    @State private var sellText = ""
    @State private var date = Date()

    var body: some View {
        let sell = Fmt.parse(sellText)
        VStack(alignment: .leading, spacing: 14) {
            Text("Exit \(trade.symbol)").font(.title3.bold())
            Form {
                LabeledContent("Buy price × qty", value: "\(Fmt.price(trade.buyPrice)) × \(trade.quantity)")
                TextField("Sell price", text: $sellText)
                DatePicker("Exit date", selection: $date, displayedComponents: .date)
                if let s = sell, s > 0 {
                    let pl = (s - trade.buyPrice) * trade.qty
                    LabeledContent("Net P/L") {
                        Text("\(Fmt.inr(pl, sign: true))  (\(Fmt.pct(pl / trade.marginUsed * 100)))")
                            .foregroundStyle(Color.pl(pl)).monospacedDigit()
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Close Trade") {
                    var t = trade
                    t.sellPrice = sell; t.exitDate = date
                    store.upsert(t); dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled((sell ?? 0) <= 0)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { sellText = Fmt.input(store.cmp(trade.symbol)) }
    }
}
