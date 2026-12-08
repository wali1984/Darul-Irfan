import Foundation

// The marks a person keeps of their own day: the five prayers (the prayer
// tracker's record) and the practices of Self-accountability. They are
// written from several places (the tracker, My Day, a notice's button, the
// app marking a practice by itself) and shown or planned from in several
// (the Prayer page, My Day, the widgets, the check-ins). Whoever writes a
// mark says so once here; whoever shows the marks or plans from them listens,
// and reads them afresh. The marks themselves stay where they are kept: the
// tracker's own record and My Day's own file, both on this phone.

extension Notification.Name {
    /// A prayer mark or a practice mark was written and saved. Posted on the
    /// main thread by the code that wrote it; no object and no user info.
    static let devotionalMarksChanged = Notification.Name("DarulIrfan.devotionalMarksChanged")
}

enum DevotionalMarks {
    /// Says that a mark was written. Call it after the write is saved.
    @MainActor
    static func changed() {
        NotificationCenter.default.post(name: .devotionalMarksChanged, object: nil)
    }
}
