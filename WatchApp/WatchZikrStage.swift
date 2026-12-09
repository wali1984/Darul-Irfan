import SwiftUI
import WatchKit

// Our Sheikh's Zikr on the Watch.
//
// The Zikr is heard on the iPhone; the Watch shows where it is. While the
// iPhone says the Zikr is on, this page is the stage: the living seal, the
// session and the stage now being followed. When the iPhone says it has
// ended, the page says so and turns to the next session at once. With no
// fresh word from the iPhone nothing is called live: the page shows the
// schedule, as it always did.

struct WatchZikrStageView: View {
    let store: WatchPrayerStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let now = WatchClock.now(context.date)
            ScrollView {
                VStack(spacing: 8) {
                    if let snapshot = store.snapshot {
                        content(snapshot: snapshot, state: snapshot.zikrState(at: now), now: now)
                    } else {
                        noSchedule
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 4)
            }
            .watchReads(store.snapshot)
        }
        .navigationTitle("Zikr")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func content(snapshot: PrayerWidgetSnapshot, state: WatchZikrState, now: Date) -> some View {
        switch state {
        case .live(let live, let session):
            WatchLivingSeal(diameter: 48)
            HStack(spacing: 5) {
                WatchLiveDot(size: 7)
                Text("Live Zikr")
                    .font(.headline)
                    .foregroundStyle(WatchTheme.gold)
            }
            .accessibilityElement(children: .combine)
            Text("Our Sheikh")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let stage = live.stage(urdu: snapshot.readsRightToLeft ?? false) {
                Text(verbatim: stage)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(WatchTheme.deepEmerald.opacity(0.72))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(WatchTheme.gold.opacity(0.42), lineWidth: 1)
                    )
                    .accessibilityAddTraits(.isHeader)
            }
            if let session {
                Text(verbatim: session.title)
                    .font(.caption)
                    .multilineTextAlignment(.center)
            }
            Text("The Zikr is heard on your iPhone.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            NavigationLink {
                NowPlayingView()
            } label: {
                Label("Sound", systemImage: "speaker.wave.2.fill")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .scheduledNow(let session):
            WatchLivingSeal(diameter: 52)
            Text("The zikr time has begun")
                .font(.headline)
                .foregroundStyle(WatchTheme.gold)
                .multilineTextAlignment(.center)
            Text(verbatim: session.title)
                .font(.caption)
                .multilineTextAlignment(.center)
            Text(timerInterval: now...max(now, session.endsAt), pauseTime: WatchClock.pause(at: now), countsDown: true)
                .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
                .foregroundStyle(WatchTheme.emerald)
            Text("Open Darul Irfan on your iPhone to join.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        case .next(let session, let endedAt):
            WatchLivingSeal(diameter: 52)
            if endedAt != nil {
                Text("The Zikr has ended")
                    .font(.headline)
                    .foregroundStyle(WatchTheme.gold)
                    .multilineTextAlignment(.center)
                Text("Next zikr")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Zikr begins in")
                    .font(.headline)
                    .multilineTextAlignment(.center)
            }
            Text(timerInterval: now...max(now, session.startsAt), pauseTime: WatchClock.pause(at: now), countsDown: true)
                .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
                .foregroundStyle(WatchTheme.gold)
            Text(verbatim: session.title)
                .font(.caption)
                .multilineTextAlignment(.center)
            Text(session.startsAt, format: Date.FormatStyle(date: .abbreviated, time: .shortened))
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .none(let endedAt):
            if endedAt != nil {
                WatchLivingSeal(diameter: 52)
                Text("The Zikr has ended")
                    .font(.headline)
                    .foregroundStyle(WatchTheme.gold)
                    .multilineTextAlignment(.center)
            }
            noSchedule
        }
    }

    private var noSchedule: some View {
        ContentUnavailableView(
            "No zikr schedule",
            systemImage: "arrow.triangle.2.circlepath",
            description: Text("Open Zikr on your iPhone to sync the latest schedule.")
        )
    }
}
