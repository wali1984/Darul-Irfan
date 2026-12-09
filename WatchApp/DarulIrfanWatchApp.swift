import SwiftUI
import Observation
import WatchConnectivity
import WatchKit
import WidgetKit
import UserNotifications

@main
struct DarulIrfanWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var appDelegate
    @State private var store = WatchPrayerStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchRootView(store: store)
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    Task { await store.refreshPrayerAlertsIfEnabled() }
                }
        }
    }
}

@Observable
@MainActor
final class WatchPrayerStore: NSObject, WCSessionDelegate {
    private(set) var snapshot: PrayerWidgetSnapshot?
    /// When the iPhone's word the faces were last drawn on was heard.
    @ObservationIgnored private var facesDrawnOn: Date?

    override init() {
        #if DEBUG
        snapshot = WatchFixture.snapshot ?? PrayerWidgetSnapshot.load()
        #else
        snapshot = PrayerWidgetSnapshot.load()
        #endif
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        // What the iPhone last left for this Watch, whenever it left it: the
        // sending side's own `applicationContext` is always empty here.
        receive(session.receivedApplicationContext)
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveApplicationContext applicationContext: [String: Any]
    ) {
        receive(applicationContext)
    }

    nonisolated private func receive(_ context: [String: Any]) {
        // WatchConnectivity receives the default JSONEncoder representation;
        // the App Group file uses ISO-8601 independently in snapshot.save().
        guard let data = context["prayerSnapshot"] as? Data,
              var value = try? JSONDecoder().decode(PrayerWidgetSnapshot.self, from: data) else { return }
        // Our Sheikh's Zikr as the iPhone last heard it travels beside the
        // times; a hand-over without it says the iPhone has no word of it.
        value.liveZikr = (context["liveZikr"] as? Data).flatMap {
            try? JSONDecoder().decode(WatchLiveZikr.self, from: $0)
        }
        let received = value
        Task { @MainActor in
            let before = snapshot
            received.save()
            snapshot = received
            // The complications are drawn again only for something they
            // show: while the Zikr is on the iPhone repeats its word every
            // minute, and a redraw for each would spend the day's allowance.
            // A Zikr still on renews them every few minutes, so a face goes
            // on saying live only while the iPhone goes on saying so.
            let renews = received.liveZikr?.renewsFaces(lastDrawnOn: facesDrawnOn) ?? false
            if before?.complicationContent != received.complicationContent || renews {
                facesDrawnOn = received.liveZikr?.heardAt
                WidgetCenter.shared.reloadAllTimelines()
            }
            // New times (a new day, place or method) re-plan the alerts.
            if before?.upcomingTimes != received.upcomingTimes || before?.placeName != received.placeName {
                await refreshPrayerAlertsIfEnabled()
            }
        }
    }

    /// The alerts cover the times the iPhone last sent, so they are planned
    /// again whenever new times arrive or the app opens, not only when the
    /// toggle changes: otherwise they stopped after the first few days.
    func refreshPrayerAlertsIfEnabled() async {
        guard UserDefaults.standard.bool(forKey: Self.alertsEnabledKey) else { return }
        await setPrayerAlertsEnabled(true)
    }

    static let alertsEnabledKey = "watchPrayerAlertsEnabled"

    /// The snapshot covers nine days; this keeps them all, within the
    /// Watch's 64 pending notifications.
    private static let plannedAlertLimit = 45

    func setPrayerAlertsEnabled(_ enabled: Bool) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(
            withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix("watch.prayer.") }
        )
        guard enabled, let snapshot else { return }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else { return }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let upcoming = snapshot.upcomingTimes.filter { $0.isObligatory && $0.time > Date() }
        for prayer in upcoming.prefix(Self.plannedAlertLimit) {
            let content = UNMutableNotificationContent()
            content.title = Self.alertTitle(for: prayer)
            content.body = snapshot.placeName
            content.sound = .default
            // The zone travels with the components, so the alert keeps its
            // instant if the Watch changes time zone before it fires.
            var components = calendar.dateComponents(
                [.year, .month, .day, .hour, .minute],
                from: prayer.time
            )
            components.timeZone = calendar.timeZone
            let request = UNNotificationRequest(
                identifier: "watch.prayer.\(prayer.prayerKey).\(Int(prayer.time.timeIntervalSince1970))",
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            )
            try? await center.add(request)
        }
    }

    /// The same localized titles the iPhone's alerts use.
    private static func alertTitle(for prayer: WidgetPrayerTime) -> String {
        switch prayer.prayerKey {
        case "fajr": return String(localized: "Fajr time")
        case "sunrise": return String(localized: "Sunrise time")
        case "dhuhr": return String(localized: "Dhuhr time")
        case "asr": return String(localized: "Asr time")
        case "maghrib": return String(localized: "Maghrib time")
        case "isha": return String(localized: "Isha time")
        default: return prayer.displayName
        }
    }
}

enum WatchTheme {
    static let emerald = Color(red: 0.043, green: 0.447, blue: 0.314)
    static let deepEmerald = Color(red: 0.024, green: 0.294, blue: 0.204)
    static let gold = Color(red: 0.878, green: 0.718, blue: 0.373)
    /// The light of a Zikr that is on: the emerald, bright enough to read on black.
    static let live = Color(red: 0.36, green: 0.86, blue: 0.62)
}

struct WatchRootView: View {
    let store: WatchPrayerStore
    @State private var router = WatchRouter.shared

    var body: some View {
        if let snapshot = store.snapshot {
            NavigationStack(path: Binding(get: { router.path }, set: { router.path = $0 })) {
                WatchHomeView(snapshot: snapshot, store: store)
                    .navigationDestination(for: WatchDestination.self) { destination in
                        switch destination {
                        case .stage:
                            WatchZikrStageView(store: store)
                        case .prayers:
                            WatchPrayerScheduleView(snapshot: snapshot)
                        }
                    }
            }
            .tint(WatchTheme.gold)
            // The app's own language, as the complications speak it, and
            // the place's clock, on every page. Each page turns its own
            // content round for Urdu (`watchReads`); the bar stays as the
            // Watch lays it out.
            .watchLanguage(snapshot)
            .environment(\.timeZone, snapshot.timeZone)
            // A complication's tap ("darulirfan://zikr").
            .onOpenURL { router.open($0) }
            #if DEBUG
            .onAppear {
                if let page = WatchFixture.page { router.open(page) }
            }
            #endif
        } else {
            ScrollView {
                VStack(spacing: 10) {
                    WatchLivingSeal(diameter: 64)
                    Text("Open Darul Irfan")
                        .font(.headline)
                        .foregroundStyle(WatchTheme.gold)
                    Text("Set up prayer times on your iPhone to sync them here.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct WatchHomeView: View {
    let snapshot: PrayerWidgetSnapshot
    let store: WatchPrayerStore

    var body: some View {
        GeometryReader { screen in
            page(dialHeight: max(screen.size.height, 120))
        }
        // Prayer times on the place's clock, as the iPhone app shows them.
        .environment(\.timeZone, snapshot.timeZone)
        // No title: the bar's line is the dial's room. The place is named
        // at the foot of the page.
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The first screenful is the dial (`WatchSignatureFace`); the cards
    /// follow under it, a turn of the crown away.
    private func page(dialHeight: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: 10) {
                WatchSignatureFace(snapshot: snapshot)
                    .frame(height: dialHeight)

                TimelineView(.periodic(from: .now, by: 30)) { context in
                    WatchAzanCard(snapshot: snapshot, date: WatchClock.now(context.date))
                }

                if let metrics = snapshot.devotionalMetrics {
                    WatchDevotionalMetricsView(metrics: metrics, date: Date())
                }

                NavigationLink(value: WatchDestination.stage) {
                    Label("Zikr", systemImage: "heart.circle.fill")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                NavigationLink(value: WatchDestination.prayers) {
                    Label("Prayer times", systemImage: "clock.fill")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                NavigationLink {
                    WatchSettingsView(store: store)
                } label: {
                    Label("Preferences", systemImage: "gearshape.fill")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                VStack(spacing: 1) {
                    Text(verbatim: snapshot.placeName)
                    Text(snapshot.hijriText(on: Date()))
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            }
        }
        .watchReads(snapshot)
    }
}

private struct WatchDevotionalMetricsView: View {
    let metrics: WidgetDevotionalMetrics
    /// The day being shown: counts from an earlier day read as nothing yet.
    let date: Date

    var body: some View {
        let prayers = metrics.completedPrayers(on: date)
        HStack(spacing: 7) {
            metric(
                label: "Prayer",
                value: "\(prayers)/\(metrics.prayerGoal)",
                progress: metrics.prayerGoal > 0
                    ? Double(prayers) / Double(metrics.prayerGoal)
                    : 0,
                icon: "checkmark"
            )
            metric(
                label: "Quran",
                value: metrics.quranSurahNumber.map(String.init) ?? "—",
                progress: metrics.quranSurahNumber.map { Double($0) / 114.0 } ?? 0,
                icon: "book.fill"
            )
            metric(
                label: "Zikr",
                value: metrics.tasbihCount.formatted(),
                progress: tasbihProgress,
                icon: "sparkles"
            )
        }
        .accessibilityElement(children: .contain)
    }

    private func metric(
        label: LocalizedStringKey,
        value: String,
        progress: Double,
        icon: String
    ) -> some View {
        VStack(spacing: 2) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.13), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: min(max(progress, 0), 1))
                    .stroke(WatchTheme.gold, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: icon).font(.system(size: 8, weight: .semibold))
            }
            .frame(width: 30, height: 30)
            .watchDrawnAsIs()
            Text(verbatim: value).font(.caption2.weight(.bold).monospacedDigit())
            Text(label).font(.system(size: 8)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var tasbihProgress: Double {
        guard let target = metrics.tasbihTarget, target > 0 else {
            return metrics.zikrCompletions(on: date) > 0 ? 1 : 0
        }
        return Double(metrics.tasbihCount) / Double(target)
    }
}

private struct WatchAzanCard: View {
    let snapshot: PrayerWidgetSnapshot
    let date: Date
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        VStack(spacing: 3) {
            // The prayer cards' rule (`PrayerFocusRule`): the prayer whose time
            // it is while it is Now, else the next prayer with the last one.
            // The Watch keeps no marks of its own: it goes by the marks the
            // iPhone last sent with the times, and by the time alone for a day
            // the iPhone sent none for.
            if let focus = snapshot.focus(at: date) {
                let clock = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: snapshot.timeZone)
                if focus.isNow {
                    Label {
                        Text("Now: \(focus.prayer.displayName)")
                    } icon: {
                        Image(systemName: "moon.stars.fill")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WatchTheme.gold)
                } else {
                    Label(focus.prayer.displayName, systemImage: "moon.stars.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WatchTheme.gold)
                }
                // Stops at 0:00 at the azan (or the window's end) rather than
                // counting up.
                Text(timerInterval: snapshot.countdownInterval(for: focus, at: date), countsDown: true)
                    .font(.system(.title2, design: .rounded).weight(.medium).monospacedDigit())
                if focus.isNow, let end = focus.windowEnd {
                    Text("Ends \(end.formatted(clock))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("until azan · \(focus.prayer.time.formatted(clock))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let last = focus.last {
                        WatchLastPrayerLine(last: last, mark: snapshot.mark(of: last), clock: clock)
                    }
                }
            } else {
                Text("Open the iPhone app to refresh prayer times.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(WatchTheme.deepEmerald.opacity(isLuminanceReduced ? 0.3 : 0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(WatchTheme.gold.opacity(0.42), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }
}

/// The last prayer before the next one, with the mark the iPhone last sent
/// for it (none when it sent no marks for its day).
private struct WatchLastPrayerLine: View {
    let last: WidgetPrayerTime
    let mark: WidgetPrayerMark?
    let clock: Date.FormatStyle

    var body: some View {
        HStack(spacing: 3) {
            if let mark {
                Image(systemName: mark.symbolName ?? "circle")
                    .foregroundStyle(mark.isMarked ? WatchTheme.gold : Color.secondary)
                    .accessibilityHidden(true)
            }
            Text(verbatim: last.displayName)
            Text(verbatim: last.time.formatted(clock))
                .monospacedDigit()
            if let mark {
                Text(verbatim: "·")
                    .accessibilityHidden(true)
                Text(LocalizedStringKey(mark.word))
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.top, 2)
    }
}

private struct WatchPrayerScheduleView: View {
    let snapshot: PrayerWidgetSnapshot

    var body: some View {
        List {
            Section("Today") {
                ForEach(
                    Array(snapshot.times(onSameDayAs: Date()).prefix(7).enumerated()),
                    id: \.offset
                ) { _, prayer in
                    HStack {
                        Text(prayer.displayName)
                        Spacer()
                        Text(prayer.time, style: .time)
                            .monospacedDigit()
                            .foregroundStyle(prayer.isObligatory ? WatchTheme.gold : Color.gray)
                    }
                }
            }
        }
        .environment(\.timeZone, snapshot.timeZone)
        .watchReads(snapshot)
        .navigationTitle("Prayer times")
    }
}

private struct WatchSettingsView: View {
    let store: WatchPrayerStore
    @AppStorage("watchPrayerAlertsEnabled") private var alertsEnabled = false

    var body: some View {
        List {
            Toggle("Prayer alerts", isOn: $alertsEnabled)
                .onChange(of: alertsEnabled) { _, enabled in
                    Task { await store.setPrayerAlertsEnabled(enabled) }
                }
            Text("Prayer calculations and preferences sync privately from your iPhone.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .watchReads(store.snapshot)
        .navigationTitle("Preferences")
    }
}

/// The Silsila's seal on the Watch app's own screen: it draws itself in
/// with a ring of light, then breathes a gold halo while a glint travels its
/// rim. Held still for Reduce Motion; held still and dimmed, without the
/// bright disc and halo, while the wrist is down and the screen is Always
/// On. Phases come from WatchSealMotion (shared, tested).
struct WatchLivingSeal: View {
    let diameter: CGFloat
    @State private var appeared = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    private var motion: WatchSealMotion {
        WatchSealMotion.resolve(reduceMotion: reduceMotion, luminanceReduced: isLuminanceReduced)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: motion != .animated)) { context in
            let phase = motion.phase(elapsed: context.date.timeIntervalSince(appeared))
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [WatchTheme.gold.opacity(phase.glow), .clear],
                            center: .center,
                            startRadius: diameter * 0.35,
                            endRadius: diameter * 0.82
                        )
                    )
                    .frame(width: diameter * 1.62, height: diameter * 1.62)

                Circle()
                    .fill(Color.white.opacity(motion == .dimmed ? 0 : 0.98))
                    .frame(width: diameter * 1.055, height: diameter * 1.055)
                    .shadow(color: WatchTheme.gold.opacity(phase.glow * 1.4), radius: 4 + 8 * phase.glow)

                Image("BrandEmblem")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: diameter, height: diameter)
                    .clipShape(Circle())
                    .scaleEffect(0.86 + 0.14 * phase.reveal)
                    .opacity(phase.reveal)

                // The ring of light that draws the seal in, then stays as its rim.
                Circle()
                    .trim(from: 0, to: phase.reveal)
                    .stroke(WatchTheme.gold.opacity(0.75), lineWidth: 1)
                    .frame(width: diameter * 1.055, height: diameter * 1.055)
                    .rotationEffect(.degrees(-90))

                if phase.showsSweep {
                    Circle()
                        .trim(from: 0.02, to: 0.20)
                        .stroke(
                            LinearGradient(
                                colors: [.clear, .white, WatchTheme.gold, .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                        )
                        .frame(width: diameter * 1.10, height: diameter * 1.10)
                        .rotationEffect(.degrees(phase.sweepDegrees))
                        .opacity(phase.reveal)
                }
            }
            .opacity(phase.opacity)
            // The ring of light is drawn in clockwise in every language.
            .watchDrawnAsIs()
        }
        .frame(width: diameter * 1.2, height: diameter * 1.2)
        .onAppear { appeared = Date() }
        .accessibilityElement()
        .accessibilityLabel("Darul Irfan")
    }
}
