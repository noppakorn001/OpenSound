import Foundation

/// Pure low-battery alert state, independent of Bluetooth and UI.
/// Each part alerts once per threshold as its level falls. Charging, or the
/// level climbing back past a threshold, arms that threshold again.
struct BatteryAlertTracker {
    struct Alert: Equatable {
        let part: String
        let level: Int
        let threshold: Int
    }
    static let thresholds = [20, 10]
    /// A level must rise this far above an alerted threshold before it can alert again,
    /// so readings that wobble around the threshold do not repeat the alert.
    static let rearmMargin = 5
    private var alerted: [String: Int] = [:]

    mutating func reset() { alerted.removeAll() }

    /// `level` nil or 0 means unknown (for example a closed case) and changes nothing.
    mutating func update(part: String, level: Int?, charging: Bool) -> Alert? {
        if charging { alerted[part] = nil; return nil }
        guard let level, level > 0 else { return nil }
        if let last = alerted[part], level > last + Self.rearmMargin {
            alerted[part] = Self.thresholds.filter { level <= $0 }.min()
        }
        guard let threshold = Self.thresholds.filter({ level <= $0 }).min() else { return nil }
        if let last = alerted[part], last <= threshold { return nil }
        alerted[part] = threshold
        return Alert(part: part, level: level, threshold: threshold)
    }
}

/// When the model should next wake: a status poll while connected, otherwise
/// the next reconnect attempt. Nil means nothing is due and the app can idle.
enum WakeSchedule {
    static let visiblePollInterval: TimeInterval = 5
    static let hiddenPollInterval: TimeInterval = 60

    static func next(connected: Bool, lastPoll: Date, interfaceVisible: Bool, reconnectAt: Date?) -> Date? {
        if connected {
            return lastPoll.addingTimeInterval(interfaceVisible ? visiblePollInterval : hiddenPollInterval)
        }
        return reconnectAt
    }
}
