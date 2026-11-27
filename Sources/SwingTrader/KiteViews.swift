import SwiftUI
import WebKit
import SwingTraderCore

// MARK: - Login

/// Shows Zerodha's own login page; captures the request_token from the redirect.
struct KiteLoginSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "lock.fill").foregroundStyle(.secondary)
                Text("kite.zerodha.com — log in to connect SwingTrader").font(.headline)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding()
            Divider()
            if let url = KiteClient.loginURL(apiKey: store.settings.kiteAPIKey.trimmingCharacters(in: .whitespaces)) {
                KiteWebView(url: url) { token in
                    working = true
                    Task {
                        do { try await store.completeKiteLogin(requestToken: token); dismiss() }
                        catch {
                            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                            working = false
                        }
                    }
                }
                .overlay {
                    if working {
                        ProgressView("Connecting to Kite…").padding(24)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            } else {
                ContentUnavailableView("Add your Kite API key first", systemImage: "key")
            }
            if let error {
                Divider()
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).padding(10)
            }
        }
        .frame(width: 520, height: 700)
    }
}

struct KiteWebView: NSViewRepresentable {
    let url: URL
    let onToken: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onToken: onToken) }

    func makeNSView(context: Context) -> WKWebView {
        let web = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: url))
        return web
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onToken: (String) -> Void
        var handled = false
        init(onToken: @escaping (String) -> Void) { self.onToken = onToken }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url, let token = KiteClient.requestToken(from: url) {
                decisionHandler(.cancel)   // never actually load the redirect URL
                if !handled { handled = true; onToken(token) }
                return
            }
            decisionHandler(.allow)
        }
    }
}

// MARK: - Toolbar button

struct KiteToolbarButton: View {
    @Environment(AppStore.self) private var store
    @Binding var showLogin: Bool
    @Binding var showSettings: Bool

    var body: some View {
        if !store.kiteConfigured {
            Button { showSettings = true } label: { Label("Connect Kite", systemImage: "link").labelStyle(.titleAndIcon) }
                .help("Set up Zerodha Kite sync")
        } else if !store.kiteLoggedIn {
            Button { showLogin = true } label: { Label("Kite Login", systemImage: "person.badge.key").labelStyle(.titleAndIcon) }
                .help("Kite sessions expire daily at 6:00 AM — log in to sync holdings, positions and funds")
        } else {
            Button { Task { await store.syncKite() } } label: {
                Label(store.kiteSyncing ? "Syncing…" : "Sync Kite", systemImage: "arrow.triangle.2.circlepath")
                    .labelStyle(.titleAndIcon)
            }
            .disabled(store.kiteSyncing)
            .help(store.kiteLastSync.map { "Last synced \($0.formatted(date: .omitted, time: .shortened)). Auto-syncs every 5 min." } ?? "Sync now")
        }
    }
}

// MARK: - Settings section

struct KiteSettingsSection: View {
    @Environment(AppStore.self) private var store
    @State private var secretInput = ""
    @State private var showLogin = false

    var body: some View {
        @Bindable var store = store
        Section {
            TextField("API key", text: $store.settings.kiteAPIKey)
            HStack {
                SecureField("API secret", text: $secretInput,
                            prompt: Text(store.kiteSecretSaved ? "Saved in Keychain ✓" : "Paste API secret"))
                Button("Save") { store.saveKiteSecret(secretInput); secretInput = "" }
                    .disabled(secretInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            LabeledContent("Redirect URL") {
                Text(KiteClient.suggestedRedirectURL).textSelection(.enabled).monospaced()
            }
            if let s = store.kiteSession, store.kiteLoggedIn {
                LabeledContent("Status") {
                    Text("Connected · \(s.userName ?? s.userId) (\(s.userId))").foregroundStyle(.green)
                }
                if let exp = s.expiresAt {
                    LabeledContent("Session valid until", value: exp.formatted(date: .abbreviated, time: .shortened))
                }
                HStack {
                    Button("Sync now") { Task { await store.syncKite() } }.disabled(store.kiteSyncing)
                    Button("Log out") { Task { await store.kiteLogout() } }
                }
            } else {
                Button("Log in to Kite…") { showLogin = true }.disabled(!store.kiteConfigured)
            }
            if let msg = store.kiteMessage { Text(msg).font(.caption).foregroundStyle(.secondary) }
            Toggle("Use Kite funds as capital", isOn: $store.settings.capitalFromKite)
            Toggle("Auto-add new Kite holdings as trades", isOn: $store.settings.kiteAutoAdd)
            if !store.settings.kiteIgnored.isEmpty {
                LabeledContent("Ignored in sync") {
                    VStack(alignment: .trailing) {
                        ForEach(store.settings.kiteIgnored, id: \.self) { sym in
                            HStack {
                                Text(sym)
                                Button { store.setKiteIgnored(sym, false) } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.borderless).help("Track \(sym) again")
                            }
                        }
                    }
                }
            }
            if store.kiteSecretSaved {
                Button("Remove saved Kite credentials", role: .destructive) { store.forgetKiteCredentials() }
            }
        } header: {
            Text("Zerodha Kite sync (free Personal API)")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("1. Create a free Personal app at developers.kite.trade with the redirect URL above.")
                Text("2. Paste its API key and secret here, then log in (once a day — Kite sessions end at 6:00 AM).")
                Text("Read-only: SwingTrader never places orders. SL/target are read from your Kite GTTs.")
                Link("Open Kite developer console", destination: URL(string: "https://developers.kite.trade/apps")!)
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .sheet(isPresented: $showLogin) { KiteLoginSheet() }
    }
}

// MARK: - Kite portfolio tab

struct KitePortfolioView: View {
    @Environment(AppStore.self) private var store
    @Binding var showLogin: Bool
    @Binding var showSettings: Bool

    var body: some View {
        if store.kiteHoldings.isEmpty && store.kitePositions.isEmpty && store.kiteMargins == nil {
            ContentUnavailableView {
                Label(store.kiteLoggedIn ? "Syncing with Kite…" : "Kite not connected", systemImage: "link")
            } description: {
                Text(store.kiteLoggedIn ? (store.kiteMessage ?? "")
                     : "Connect your Zerodha account to pull holdings, positions and funds. It's free and read-only.")
            } actions: {
                if !store.kiteConfigured { Button("Set up Kite…") { showSettings = true } }
                else if !store.kiteLoggedIn { Button("Log in to Kite") { showLogin = true } }
            }
        } else {
            content
        }
    }

    private var content: some View {
        let ignored = store.kiteIgnoredSet
        let tracked = Set(store.trades.filter { $0.status == .active }.map(\.symbol))
        let positions = store.kitePositions.filter { $0.quantity != 0 || ($0.pnl ?? 0) != 0 }
        return VStack(alignment: .leading, spacing: 10) {
            fundsRow
            Text("Holdings (\(store.kiteHoldings.count))").font(.headline)
            Table(store.kiteHoldings) {
                TableColumn("Script") { (h: KiteHolding) in Text(h.tradingsymbol).fontWeight(.semibold) }
                TableColumn("Qty") { (h: KiteHolding) in
                    Text(h.t1Quantity ?? 0 > 0 ? "\(h.totalQuantity) (T1 \(h.t1Quantity!))" : "\(h.totalQuantity)").monospacedDigit()
                }
                TableColumn("Avg") { (h: KiteHolding) in Text(Fmt.price(h.averagePrice)).monospacedDigit() }
                TableColumn("LTP") { (h: KiteHolding) in
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(Fmt.price(h.lastPrice)).monospacedDigit()
                        Text(Fmt.pct(h.dayChangePercentage)).font(.caption).foregroundStyle(Color.pl(h.dayChangePercentage))
                    }
                }
                TableColumn("Invested") { (h: KiteHolding) in Text(Fmt.inr(h.invested)).monospacedDigit() }
                TableColumn("Current") { (h: KiteHolding) in Text(Fmt.inr(h.currentValue)).monospacedDigit() }
                TableColumn("P&L") { (h: KiteHolding) in
                    let pl = h.currentValue - h.invested
                    Text("\(Fmt.inr(pl, sign: true))  \(Fmt.pct(h.invested > 0 ? pl / h.invested * 100 : nil))")
                        .monospacedDigit().foregroundStyle(Color.pl(pl))
                }
                TableColumn("In SwingTrader") { (h: KiteHolding) in
                    if ignored.contains(h.tradingsymbol) { Text("Ignored").foregroundStyle(.secondary) }
                    else if tracked.contains(h.tradingsymbol) { Text("Tracked").foregroundStyle(.green) }
                    else { Text("—").foregroundStyle(.secondary) }
                }
            }
            .contextMenu(forSelectionType: KiteHolding.ID.self) { ids in
                if let id = ids.first, let sym = id.split(separator: ":").last.map(String.init) {
                    if ignored.contains(sym) { Button("Track \(sym) in SwingTrader") { store.setKiteIgnored(sym, false) } }
                    else { Button("Ignore \(sym) in sync (long-term holding)") { ignoreAndRemove(sym) } }
                }
            }
            if !positions.isEmpty {
                Text("Positions today (\(positions.count))").font(.headline)
                Table(positions) {
                    TableColumn("Script") { (p: KitePosition) in Text(p.tradingsymbol).fontWeight(.semibold) }
                    TableColumn("Product") { (p: KitePosition) in Text(p.product) }
                    TableColumn("Qty") { (p: KitePosition) in Text("\(p.quantity)").monospacedDigit() }
                    TableColumn("Avg") { (p: KitePosition) in Text(Fmt.price(p.averagePrice)).monospacedDigit() }
                    TableColumn("LTP") { (p: KitePosition) in Text(Fmt.price(p.lastPrice)).monospacedDigit() }
                    TableColumn("P&L") { (p: KitePosition) in
                        Text(Fmt.inr(p.pnl, sign: true)).monospacedDigit().foregroundStyle(Color.pl(p.pnl))
                    }
                }
                .frame(height: min(CGFloat(positions.count) * 28 + 32, 180))
            }
        }
        .padding(.horizontal).padding(.bottom)
    }

    private var fundsRow: some View {
        let eq = store.kiteMargins?.equity
        let invested = store.kiteHoldings.reduce(0) { $0 + $1.invested }
        let current = store.kiteHoldings.reduce(0) { $0 + $1.currentValue }
        return HStack(spacing: 10) {
            StatCard("Available to trade", Fmt.inr(eq?.net), detail: "Kite equity funds")
            StatCard("Opening balance", Fmt.inr(eq?.available?.openingBalance))
            StatCard("Margin used", Fmt.inr(eq?.utilised?.debits))
            StatCard("Holdings invested", Fmt.inr(invested))
            StatCard("Holdings value", Fmt.inr(current))
            StatCard("Holdings P&L", Fmt.inr(current - invested, sign: true), color: .pl(current - invested),
                     detail: invested > 0 ? Fmt.pct((current - invested) / invested * 100) : nil)
        }
    }

    private func ignoreAndRemove(_ sym: String) {
        store.setKiteIgnored(sym, true)
        let ids = Set(store.trades.filter { $0.symbol == sym && $0.kiteLinked && $0.status == .active }.map(\.id))
        if !ids.isEmpty { store.delete(ids) }
    }
}
