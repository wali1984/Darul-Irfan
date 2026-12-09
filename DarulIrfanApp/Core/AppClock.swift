import Foundation

/// The time Today's prayer card goes by. A DEBUG run started with
/// `--uitesting-clock=<ISO 8601 time>` runs from that moment on, so the
/// screenshot tours can show the card at any time of day (the prayer whose
/// time it is, the next one); every other run, and every release, goes by
/// the phone's own clock.
enum AppClock {
    static let argumentPrefix = "--uitesting-clock="

    /// The time now.
    static func now() -> Date { shifted(Date()) }

    /// `date` on this clock: the phone's time, moved in a run that set the
    /// clock.
    static func shifted(_ date: Date) -> Date { date.addingTimeInterval(offset) }

    private static let offset: TimeInterval = {
        #if DEBUG
        if let argument = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix(argumentPrefix) }),
           let start = ISO8601DateFormatter().date(from: String(argument.dropFirst(argumentPrefix.count))) {
            return start.timeIntervalSinceNow
        }
        #endif
        return 0
    }()
}
