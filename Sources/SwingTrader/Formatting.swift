import SwiftUI

enum Fmt {
    private static let inrFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_IN")
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f
    }()
    private static let intFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_IN")
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f
    }()

    static func inr(_ v: Double?, sign: Bool = false) -> String {
        guard let v, v.isFinite else { return "—" }
        let s = inrFormatter.string(from: NSNumber(value: abs(v))) ?? "\(v)"
        let prefix = v < 0 ? "−" : (sign && v > 0 ? "+" : "")
        return "\(prefix)₹\(s)"
    }
    static func price(_ v: Double?) -> String {
        guard let v, v.isFinite else { return "—" }
        return inrFormatter.string(from: NSNumber(value: v)) ?? "\(v)"
    }
    static func int(_ v: Int?) -> String {
        guard let v else { return "—" }
        return intFormatter.string(from: NSNumber(value: v)) ?? "\(v)"
    }
    static func pct(_ v: Double?, sign: Bool = true) -> String {
        guard let v, v.isFinite else { return "—" }
        return String(format: sign ? "%+.2f%%" : "%.2f%%", v)
    }
    static func ratio(_ v: Double?) -> String {
        guard let v, v.isFinite else { return "—" }
        return String(format: "1 : %.2f", v)
    }

    /// Parses user input like "1,084.60" or "1084.6".
    static func parse(_ s: String) -> Double? {
        let t = s.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "₹", with: "")
            .trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : Double(t)
    }
    static func input(_ v: Double?) -> String {
        guard let v else { return "" }
        return v == v.rounded() ? String(format: "%.0f", v) : String(format: "%.2f", v)
    }
}

extension Color {
    static func pl(_ v: Double?) -> Color {
        guard let v else { return .secondary }
        return v > 0 ? .green : (v < 0 ? .red : .secondary)
    }
}
