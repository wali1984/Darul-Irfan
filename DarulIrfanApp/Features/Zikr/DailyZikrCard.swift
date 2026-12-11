import AudioToolbox
import SwiftUI

/// Our Sheikh's card on the Zikr tab: one card for Daily Zikr and the
/// Tahajjud zikr (owner, 2026-12-05: "Our Sheikh widget serve both Daily Zikr
/// and Tahajjud Zikr"), where the Tahajjud zikr had a panel of its own under
/// it.
///
/// While Our Sheikh's Zikr is not live it counts to whichever of the two
/// sessions begins next, or is in its scheduled time now: that session's name
/// as the small heading, the time left on a ring, this phone's time and
/// Pakistan's, and under them one line with the other session's next start.
/// While it is live, in either session's hours, the heading names the session
/// that is live, with "On air now" and the stage being followed. One Join,
/// greyed until Our Sheikh's Zikr is live and then gold, opening Our Sheikh's
/// live stage with the app's own live sound (owner, 2026-11-06: "we use our
/// stream for daily zikr and our relay for tahajjud zikr"; never the YouTube
/// stream, never Paltalk); one who leads Our Sheikh can start it from there.
/// One Reminders menu holding the existing choices, and the recorded zikr
/// folded under Join. The Markaz look (owner, 11 December 2026): the seal
/// in the gold ring at the card's heart, "OUR SHEIKH | Live feed from
/// Paltalk" (a title only: Join keeps the app's own stage and sound), the
/// countdown in three tiles, the two clocks in pills; off air the card
/// counts to Daily Online Zikr alone. The "Our Sheikh" button for members
/// left the card; one who leads Our Sheikh still starts the Zikr from the
/// card's Start, which opens Our Sheikh's Halqah. The screen keeps the live state current
/// (`ZikrHomeViewModel.followLive`), so the card does not ask itself.
struct DailyZikrCard: View {
    let broadcast: LiveBroadcast
    /// Our Sheikh's Zikr while it is live, in Daily Zikr's hours or the
    /// Tahajjud zikr's; nil otherwise. This alone makes the card live.
    let sheikhLive: SheikhLiveZikr?
    /// Daily Zikr's session in the schedule, for the countdown and the
    /// reminder before it; nil when the schedule has none.
    let dailySession: ZikrSession?
    /// The Tahajjud zikr's session in the schedule, likewise.
    let tahajjudSession: ZikrSession?
    /// The channel's recordings of earlier sessions, newest first.
    let recordings: [OfficialFeedItem]
    /// The official notification when the Zikr goes live (push), which
    /// covers both sessions.
    let alertsWhenLive: Binding<Bool>
    /// The local reminder before Daily Zikr; nil without that session.
    let reminderBeforeDaily: Binding<Bool>?
    /// The local reminder before the Tahajjud zikr; nil without that session.
    let reminderBeforeTahajjud: Binding<Bool>?
    /// Opens Our Sheikh's live stage with the live sound.
    let join: () -> Void
    /// Plays one recording.
    let playRecording: (OfficialFeedItem) -> Void
    /// Opens Our Sheikh's Halqah, where one who leads it starts the Zikr.
    var openSheikh: (() -> Void)? = nil
    /// When Our Sheikh's Zikr last ended, as far as this phone knows: the
    /// card counts to the next session from then, not to the scheduled end
    /// of the one that is over.
    var sheikhEndedAt: Date? = nil

    @State private var showsRecordings = false
    @State private var canLeadSheikh = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale

    private var isLive: Bool { sheikhLive != nil }
    private var inUrdu: Bool { DIBrand.readsUrdu(locale) }
    private var joinState: DailyZikrPresentation.Join {
        DailyZikrPresentation.join(sheikhLive: isLive, canLead: canLeadSheikh && openSheikh != nil)
    }

    var body: some View {
        // Re-read every thirty seconds: which session the card stands for
        // and the countdown's state; the digits count each second by
        // themselves.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(at: context.date)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .task(id: scenePhase) {
            guard openSheikh != nil, scenePhase == .active else { return }
            canLeadSheikh = false
            let service = MemberGroupService()
            if await service.isSignedIn,
               let groups = try? await service.groups(),
               let group = groups.groups.first(where: { $0.id == "our-sheikh" }) {
                canLeadSheikh = group.canManage ?? (group.myRole == .admin || group.myRole == .administrator || groups.role == .superadmin)
            }
        }
        .onChange(of: sheikhLive?.stageID) { old, new in
            // A new latifa, muraqaba or the Shajra while the card is on
            // screen: a chime, since the mic may have dropped as it changed.
            // Never for the opening recitations or the room's phases.
            if old != nil, let new, new != old, SheikhLiveZikr.chimes(stageID: new) {
                AudioServicesPlaySystemSound(1013)
                DIHaptics.success()
            }
        }
    }

    private func content(at now: Date) -> some View {
        // Not live: the session that begins next, or is in its time now.
        let counting = isLive ? nil : OurSheikhCard.counting(
            daily: dailySession, tahajjud: tahajjudSession, at: now, endedAt: sheikhEndedAt
        )
        // Off air the card counts to Daily Online Zikr alone (owner, 11
        // December 2026: "another card shows up during the zikr"); one who
        // leads Our Sheikh still sees Start for the session counted to.
        let offAir = isLive ? nil : OurSheikhCard.offAir(
            daily: dailySession, tahajjud: tahajjudSession, at: now, endedAt: sheikhEndedAt
        )
        let named = OurSheikhCard.named(
            isLive: isLive,
            counting: joinState == .start ? counting : offAir,
            at: now
        )
        return VStack(alignment: .center, spacing: 12) {
            statusRow
            OurSheikhEmblemRing(
                progress: offAir.map { ZikrCountdown.ringProgress($0.window, at: now) } ?? 1,
                live: isLive
            )
            titleRow
            sessionName(named)
            if isLive {
                onAirPanel
                if let stage = sheikhLive?.stage(urdu: inUrdu) {
                    ZikrCueBanner(cue: LiveCue(text: stage, sender: nil, at: sheikhLive?.stageAt ?? Date()))
                }
            } else if let offAir {
                OurSheikhCountdown(counting: offAir, now: now)
            }
            if broadcast.state == .scheduled, let start = broadcast.scheduledStart {
                Label(start.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                    .diInterfaceFont(.subheadline, weight: .semibold)
                    .foregroundStyle(.white)
            }
            if let note = DailyZikrPresentation.note(for: broadcast) {
                Text(verbatim: note)
                    .diInterfaceFont(.subheadline)
                    .foregroundStyle(.white.opacity(0.86))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            joinButton(named)
            if !isLive {
                // Says only what the server reports: nothing here claims the
                // zikr is on before Our Sheikh's Zikr is live.
                Text("The Zikr appears here, live, when it begins. Turn on a reminder below to be told when.")
                    .diInterfaceFont(.caption, weight: .medium)
                    .foregroundStyle(.white.opacity(0.68))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .fixedSize(horizontal: false, vertical: true)
            }
            OurSheikhRemindersMenu(
                alertsWhenLive: alertsWhenLive,
                reminderBeforeDaily: reminderBeforeDaily,
                reminderBeforeTahajjud: reminderBeforeTahajjud
            )
            if !recordings.isEmpty {
                Rectangle()
                    .fill(Color.white.opacity(0.16))
                    .frame(height: 1)
                    .accessibilityHidden(true)
                recordingsList
            }
        }
    }

    // MARK: Header

    /// The state at the trailing top: "OFF AIR", or the red pulse and
    /// "LIVE" while Our Sheikh's Zikr is on air.
    private var statusRow: some View {
        HStack(spacing: 6) {
            Spacer(minLength: 0)
            if isLive {
                DILivePulse(color: Color(hex: 0xFF5C5C), size: 9)
            }
            Text(LocalizedStringKey(DailyZikrPresentation.statusKey(sheikhLive: isLive, broadcast: broadcast.state)))
                .diInterfaceFont(.caption2, weight: .heavy)
                .tracking(inUrdu ? 0 : 1.2)
                .foregroundStyle(isLive ? Color(hex: 0x064B34) : Color.white.opacity(0.86))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(isLive ? Color.white : Color.white.opacity(0.14), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(isLive ? 0 : 0.22), lineWidth: 1))
        }
        .accessibilityElement(children: .combine)
    }

    /// "OUR SHEIKH | Live feed from Paltalk": the card's title only; Join
    /// keeps its route (the app's own live stage and sound).
    private var titleRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { sheikhTitle; titleDivider; feedTitle }
            VStack(spacing: 4) { sheikhTitle; feedTitle }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var sheikhTitle: some View {
        Text("Our Sheikh")
            .diInterfaceFont(.title3, weight: .heavy, scaledSize: inUrdu ? nil : 22)
            .tracking(inUrdu ? 0 : 2)
            .textCase(inUrdu ? nil : .uppercase)
            .foregroundStyle(.white)
    }

    private var titleDivider: some View {
        Rectangle().fill(Color(hex: 0xE9CE86).opacity(0.6)).frame(width: 1, height: 18).accessibilityHidden(true)
    }

    private var feedTitle: some View {
        Text("Live feed from Paltalk")
            .diInterfaceFont(.subheadline, weight: .medium, scaledSize: inUrdu ? nil : 14.5)
            .foregroundStyle(Color(hex: 0xF3E2B0))
    }

    /// The session's name, small: the one that is live, or Daily Online
    /// Zikr while off air (the session a leader starts, for one who leads).
    private func sessionName(_ named: SheikhLiveZikr.Session) -> some View {
        Text(LocalizedStringKey(OurSheikhCard.nameKey(named)))
            .diInterfaceFont(.caption, weight: .heavy, scaledSize: inUrdu ? nil : 12)
            .tracking(inUrdu ? 0 : 2)
            .textCase(.uppercase)
            .foregroundStyle(Color(hex: 0xE9CE86))
    }

    // MARK: Live

    private var onAirPanel: some View {
        HStack(spacing: 10) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .diInterfaceFont(.title3)
                .foregroundStyle(DIColor.goldGlow)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("On air now")
                    .diInterfaceFont(.subheadline, weight: .bold)
                    .foregroundStyle(.white)
                Text(verbatim: DailyZikrPresentation.onAirDetail(startedAt: sheikhLive?.startedAt, locale: locale))
                    .diInterfaceFont(.caption, weight: .medium)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: Join

    /// Always shown; greyed until Our Sheikh's Zikr is live, then gold,
    /// opening its live stage with the live sound. It names the session the
    /// heading names; one who leads Our Sheikh sees "Start" before it begins.
    private func joinButton(_ named: SheikhLiveZikr.Session) -> some View {
        let state = joinState
        let available = state != .unavailable
        return Button {
            DIHaptics.light()
            switch state {
            case .joinLive: join()
            case .start: openSheikh?()
            case .unavailable: break
            }
        } label: {
            Label(LocalizedStringKey(OurSheikhCard.joinKey(named, starts: state == .start)), systemImage: "headphones")
                .diInterfaceFont(.subheadline, weight: .bold)
                .foregroundStyle(available ? Color(hex: 0x064B34) : Color.white.opacity(0.62))
                .frame(maxWidth: .infinity, minHeight: 50)
                .background { joinFill(available) }
                .contentShape(Capsule())
        }
        .buttonStyle(DIPressableStyle())
        .disabled(!available)
        .accessibilityHint(available ? Text("") : Text("Available when the Zikr is live"))
    }

    @ViewBuilder
    private func joinFill(_ available: Bool) -> some View {
        if available {
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [Color(hex: 0xFFE9A8), Color(hex: 0xE0B75F), Color(hex: 0xC99A3A)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(Capsule().stroke(Color(hex: 0xFFE9A8).opacity(0.9), lineWidth: 1))
                .diShimmer()
                .shadow(color: DIColor.goldGlow.opacity(0.55), radius: 13)
        } else {
            Capsule()
                .fill(Color.white.opacity(0.08))
                .overlay(Capsule().stroke(Color.white.opacity(0.20), lineWidth: 1))
        }
    }

    // MARK: Recorded zikr

    /// Earlier sessions to play, folded away until opened. Every recording
    /// carries the same title, so each is named by when it was streamed.
    private var recordingsList: some View {
        DisclosureGroup(isExpanded: $showsRecordings) {
            VStack(spacing: 0) {
                ForEach(recordings) { item in
                    Button {
                        DIHaptics.light()
                        playRecording(item)
                    } label: {
                        ZikrRecordingRow(item: item)
                    }
                    .buttonStyle(DIPressableStyle())
                    if item.id != recordings.last?.id {
                        Rectangle()
                            .fill(Color.white.opacity(0.12))
                            .frame(height: 1)
                            .accessibilityHidden(true)
                    }
                }
            }
            .padding(.top, DISpacing.xs)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "play.rectangle.on.rectangle")
                    .diInterfaceFont(.body, weight: .semibold)
                    .accessibilityHidden(true)
                Text("Recorded zikr")
                    .diInterfaceFont(.subheadline, weight: .bold)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Spacer(minLength: DISpacing.sm)
                if !showsRecordings {
                    Text(verbatim: "\(recordings.count)")
                        .diInterfaceFont(.caption, weight: .semibold)
                        .opacity(0.7)
                }
            }
            .foregroundStyle(.white)
            .frame(minHeight: 48)
        }
        .tint(Color.white.opacity(0.75))
    }

    // MARK: Surface

    /// The emerald hero surface with its aurora, a slowly turning gold
    /// octagram, and a gold edge while live.
    private var cardBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        return ZStack {
            DIHeroBackground(cornerRadius: 30)
            ZikrTurningOctagram(size: 240)
                .offset(x: 80, y: -70)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .clipShape(shape)
            ZikrTurningOctagram(size: 200)
                .offset(x: -70, y: 70)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .clipShape(shape)
            if isLive {
                shape.stroke(Color(hex: 0xE0B75F).opacity(0.65), lineWidth: 1.5)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Countdown

/// The time left before Daily Online Zikr (owner, 11 December 2026: the
/// off-air card counts to it alone) in three glass tiles, hours, minutes and
/// seconds, ticking each second; then this phone's time and Pakistan's in
/// two pills. While the session is in its scheduled time and not yet live:
/// "Zikr in progress" and the time left in it. The rest is re-read every
/// thirty seconds, with the card.
private struct OurSheikhCountdown: View {
    let counting: OurSheikhCard.Counting
    let now: Date
    @Environment(\.locale) private var locale

    var body: some View {
        let window = counting.window
        let active = window.isActive(at: now)
        let target = active ? window.end : window.start
        VStack(spacing: 12) {
            VStack(spacing: 10) {
                Text(active ? "Zikr in progress" : "Next Zikr begins in")
                    .diInterfaceFont(.footnote, weight: .medium)
                    .foregroundStyle(.white.opacity(0.86))
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let parts = OurSheikhCard.tiles(until: target, at: context.date)
                    HStack(spacing: 10) {
                        OurSheikhTile(value: parts.hours, unit: "HOURS")
                        OurSheikhTile(value: parts.minutes, unit: "MIN")
                        OurSheikhTile(value: parts.seconds, unit: "SEC")
                    }
                    .environment(\.layoutDirection, .leftToRight)
                }
                .accessibilityHidden(true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(active ? "Zikr in progress" : "Next Zikr begins in"))
            .accessibilityValue(Text(target, style: .timer))
            OurSheikhClockPills(
                lines: ZikrTimeLine.text(for: window.start, session: counting.session, locale: locale)
                    .split(separator: "\n").map(String.init)
            )
        }
        .frame(maxWidth: .infinity)
    }
}

/// One glass tile of the countdown: two digits over its unit.
private struct OurSheikhTile: View {
    let value: Int
    let unit: LocalizedStringKey
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(spacing: 2) {
            Text(verbatim: String(format: "%02d", value))
                .font(.system(size: 32, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(unit)
                .diInterfaceFont(.caption2, weight: .bold, scaledSize: DIBrand.readsUrdu(locale) ? nil : 9.5)
                .tracking(DIBrand.readsUrdu(locale) ? 0 : 1.2)
                .foregroundStyle(Color(hex: 0xE9CE86))
                .lineLimit(1)
        }
        .frame(width: 70, height: 62)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.05)],
                                     startPoint: .top, endPoint: .bottom))
        )
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.18), lineWidth: 1))
    }
}

/// "Your time: …" and "In Pakistan: …" side by side in two pills, or one
/// under the other when they do not fit.
private struct OurSheikhClockPills: View {
    let lines: [String]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { pills }
            VStack(spacing: 6) { pills }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var pills: some View {
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
            Text(verbatim: line)
                .diInterfaceFont(.caption, weight: .semibold)
                .foregroundStyle(.white.opacity(0.86))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.10), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
        }
    }
}

/// The emblem at the heart of the card: the living seal on a breathing gold
/// halo, slow rays turning behind it, inside the gold ring whose arc is the
/// time gone toward the next Daily Zikr, with a glowing bead at its tip. It
/// fills clockwise in both reading directions, as a clock's hand turns.
private struct OurSheikhEmblemRing: View {
    let progress: Double
    let live: Bool
    var diameter: CGFloat = 176

    @State private var shown: Double = 0
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // The rays: a repeating gold sweep, softened to a circle.
            AngularGradient(
                gradient: Gradient(colors: Array(repeating: [DIColor.goldGlow.opacity(0.0), DIColor.goldGlow.opacity(0.22)], count: 12).flatMap { $0 }),
                center: .center
            )
            .mask(Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center,
                                               startRadius: diameter * 0.18, endRadius: diameter * 0.5)))
            .frame(width: diameter - 10, height: diameter - 10)
            .rotationEffect(.degrees(turning ? 360 : 0))
            Circle()
                .fill(RadialGradient(colors: [DIColor.goldGlow.opacity(0.30), DIColor.goldGlow.opacity(0)],
                                     center: .center, startRadius: 0, endRadius: (diameter - 30) / 2))
                .frame(width: diameter - 30, height: diameter - 30)
                .diBreathingGlow(color: DIColor.goldGlow.opacity(0.5), maxRadius: 18)
            Circle()
                .stroke(Color.white.opacity(0.14), lineWidth: 5)
                .frame(width: diameter, height: diameter)
            Circle()
                .trim(from: 0, to: shown)
                .stroke(
                    AngularGradient(
                        gradient: Gradient(colors: [DIColor.goldGlow.opacity(0.25), DIColor.goldGlow]),
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(max(1, shown * 360))
                    ),
                    style: StrokeStyle(lineWidth: 5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .frame(width: diameter, height: diameter)
                .environment(\.layoutDirection, .leftToRight)
            Circle()
                .fill(Color(hex: 0xFFF4CF))
                .frame(width: 8, height: 8)
                .diBreathingGlow(color: DIColor.goldGlow, maxRadius: 8)
                .offset(y: -diameter / 2)
                .rotationEffect(.degrees(shown * 360))
                .environment(\.layoutDirection, .leftToRight)
            DILivingSealMark(diameter: 84)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
        .onAppear {
            update(progress)
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 80).repeatForever(autoreverses: false)) { turning = true }
        }
        .onChange(of: progress) { _, value in update(value) }
    }

    private func update(_ value: Double) {
        let clamped = min(max(value, 0), 1)
        if reduceMotion {
            shown = clamped
        } else {
            withAnimation(.easeInOut(duration: 0.9)) { shown = clamped }
        }
    }
}

// MARK: - Reminders

/// One menu for the card's existing choices: the official notification when
/// the Zikr goes live (push, for both sessions), the reminder before Daily
/// Zikr and the reminder before the Tahajjud zikr (local, each with its own
/// lead time as before). Each stays the setting it was, so a reminder a
/// member already has on stays on; the menu only puts them together.
private struct OurSheikhRemindersMenu: View {
    let alertsWhenLive: Binding<Bool>
    let reminderBeforeDaily: Binding<Bool>?
    let reminderBeforeTahajjud: Binding<Bool>?

    private var summary: String {
        ZikrReminderSummary.text(
            beforeDaily: reminderBeforeDaily?.wrappedValue,
            beforeTahajjud: reminderBeforeTahajjud?.wrappedValue,
            whenLive: alertsWhenLive.wrappedValue
        )
    }

    var body: some View {
        Menu {
            Toggle(isOn: alertsWhenLive) {
                Label("When it goes live", systemImage: "bell.badge")
            }
            if let reminderBeforeDaily {
                Toggle(isOn: reminderBeforeDaily) {
                    Label("\(ZikrReminders.leadMinutes) minutes before Daily Online Zikr", systemImage: "clock")
                }
            }
            if let reminderBeforeTahajjud {
                Toggle(isOn: reminderBeforeTahajjud) {
                    Label("\(ZikrReminders.leadMinutes) minutes before Tahajjud Zikr", systemImage: "moon")
                }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "bell")
                    .diInterfaceFont(.body, weight: .semibold)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Reminders")
                        .diInterfaceFont(.subheadline, weight: .semibold)
                    Text(verbatim: summary)
                        .diInterfaceFont(.footnote)
                        .opacity(0.85)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.up.chevron.down")
                    .diInterfaceFont(.caption2, weight: .bold)
                    .opacity(0.8)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 48)
            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Color.white.opacity(0.22), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityLabel(Text("Reminders"))
        .accessibilityValue(Text(verbatim: summary))
    }
}

// MARK: - Pieces

/// The host's current latifa or muraqaba, exactly as written in the room.
private struct ZikrCueBanner: View {
    let cue: LiveCue

    var body: some View {
        HStack(spacing: DISpacing.sm) {
            Image(systemName: "bell.and.waves.left.and.right.fill")
                .diInterfaceFont(.title3)
                .foregroundStyle(DIColor.primaryDeep)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: cue.text)
                    .diInterfaceFont(.title3, weight: .bold)
                    .foregroundStyle(DIColor.primaryDeep)
                Text("Now in the zikr · \(cue.at.formatted(.relative(presentation: .named)))")
                    .diInterfaceFont(.caption)
                    .foregroundStyle(DIColor.primaryDeep.opacity(0.75))
            }
            Spacer(minLength: 0)
        }
        .padding(DISpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DIGradient.goldSheen, in: RoundedRectangle(cornerRadius: DIRadius.md, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// One recorded session: a gold play mark, its day, and the time it was
/// streamed.
private struct ZikrRecordingRow: View {
    let item: OfficialFeedItem

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "play.fill")
                .diInterfaceFont(.caption2)
                .foregroundStyle(Color(hex: 0x064B34))
                .frame(width: 28, height: 28)
                .background(
                    Circle().fill(
                        LinearGradient(
                            colors: [Color(hex: 0xFFE9A8), Color(hex: 0xE0B75F)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
                .shadow(color: DIColor.goldGlow.opacity(0.35), radius: 6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.publishedAt, format: .dateTime.weekday(.wide).day().month(.wide))
                    .diInterfaceFont(.subheadline, weight: .semibold)
                Text(item.publishedAt, format: .dateTime.hour().minute())
                    .diInterfaceFont(.footnote)
                    .monospacedDigit()
                    .opacity(0.85)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(.white)
        .padding(.vertical, 9)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
