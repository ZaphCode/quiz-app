import Foundation

enum Fmt {
    static func pct(_ c: Int, _ t: Int) -> String { "\(t == 0 ? 0 : Int((Double(c) / Double(t) * 100).rounded()))%" }

    static func clock(_ ms: Double) -> String {
        let s = max(0, Int((ms / 1000).rounded(.up)))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    static func duration(_ sec: Int) -> String {
        if sec < 60 { return "\(sec)s" }
        let m = sec / 60
        return m < 60 ? "\(m)m \(sec % 60)s" : "\(m / 60)h \(m % 60)m"
    }

    static func shortDuration(_ sec: Int) -> String {
        if sec < 60 { return "\(sec)s" }
        let m = Int((Double(sec) / 60).rounded())
        return m < 60 ? "\(m)m" : "\(m / 60)h \(m % 60)m"
    }

    static func date(_ d: Date) -> String {
        d.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    /// Time if today, weekday this week, else "Nov 30".
    static func shortDate(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        if Date().timeIntervalSince(d) < 6 * 86_400 { return d.formatted(.dateTime.weekday(.abbreviated)) }
        return d.formatted(.dateTime.month(.abbreviated).day())
    }

    static func iso(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }
}

enum ScoreLevel {
    case ok, warn, err
    init(_ correct: Int, _ total: Int) {
        let p = total == 0 ? 0 : Double(correct) / Double(total)
        self = p >= 0.8 ? .ok : p >= 0.6 ? .warn : .err
    }
}
