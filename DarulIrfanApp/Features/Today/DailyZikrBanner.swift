import Foundation

enum DailyZikrBanner {
    /// Today's live strip and its Upcoming card name the session as the Zikr
    /// tab's card does: "Daily Online Zikr" (owner, 2026-12-09). A catalogue
    /// key; the old one stays in the catalogue.
    static let title = "Daily Online Zikr with Sheikh-ul-Mukarram Hazrat Abdul Qadeer Awan MZA"
    enum Phase: Equatable { case upcoming, live }
    static func phase(start: Date, end: Date, now: Date) -> Phase? {
        if now < start.addingTimeInterval(-1800) || now >= end { return nil }
        return now < start ? .upcoming : .live
    }
}
