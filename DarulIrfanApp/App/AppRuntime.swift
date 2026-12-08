import Foundation

/// The one set of services this run of the app has.
///
/// The window makes them when it first appears (`DarulIrfanApp.launch`). A
/// button pressed on a notice can start the app with no window at all, and
/// its answer needs the same database and settings: both ask here, so the
/// services are made once whichever comes first, and never twice.
@MainActor
enum AppRuntime {
    private static var making: Task<AppDependencies, Error>?

    /// The services, made on the first call. A failed attempt is forgotten,
    /// so the launch screen's "try again" really tries again.
    static func dependencies() async throws -> AppDependencies {
        if let making { return try await making.value }
        let task = Task { @MainActor in try await AppDependencies.live() }
        making = task
        do {
            return try await task.value
        } catch {
            if making == task { making = nil }
            throw error
        }
    }
}
