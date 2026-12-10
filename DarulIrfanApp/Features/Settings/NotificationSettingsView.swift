import AVFoundation
import Observation
import SwiftUI
import UIKit
import UserNotifications

/// Notifications: one screen for every alert and reminder. Permission
/// status; the prayer alerts (per-prayer styles, the pre-prayer and iqamah
/// reminders); the zikr reminders (each session's "10 minutes before" and
/// Daily Zikr going live, the same settings the Zikr tab uses); the check-ins
/// and words of appreciation; Halqah notifications; the official alerts and
/// their topics; the event reminders that are set; a test reminder; and the
/// alert sound and full azan.
@MainActor
struct NotificationSettingsView: View {
    private let appState: AppState
    private let dependencies: AppDependencies
    @State private var viewModel: NotificationSettingsViewModel
    @State private var zikrReminders: ZikrReminderSettingsModel
    @State private var halqahNotices: HalqahNoticesModel
    /// Signed in to the private groups on this phone.
    @State private var isHalqahMember = false
    @State private var eventsWithReminders: [CommunityEvent] = []
    @State private var liveAlertsDenied = false
    @State private var officialAlertsDenied = false
    /// What "Send one now" found to send, said under its button.
    @State private var encouragementSample: EncouragementCenter.Sample?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale

    /// `halqahNotices` is the Halqah tab's own switch, so a change made here
    /// shows on the tab at once; without it the screen uses its own.
    init(dependencies: AppDependencies, appState: AppState, halqahNotices: HalqahNoticesModel? = nil) {
        self.appState = appState
        self.dependencies = dependencies
        _viewModel = State(initialValue: NotificationSettingsViewModel(notifications: dependencies.notifications))
        _zikrReminders = State(initialValue: ZikrReminderSettingsModel(
            notifications: dependencies.notifications,
            calculator: dependencies.prayerCalculation
        ))
        _halqahNotices = State(initialValue: halqahNotices ?? HalqahNoticesModel())
    }

    var body: some View {
        List {
            permissionSection
            alertStylesSection
            preReminderSection
            iqamahSection
            zikrSection
            encouragementSection
            halqahSection
            officialAlertsSection
            eventRemindersSection
            testReminderSection
            soundSection
        }
        .diInterfaceFont(.body)
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .diScreenBackground()
        .tint(DIColor.actionForeground)
        .toggleStyle(SwitchToggleStyle(tint: DIColor.primary))
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadGathered()
        }
        .task(id: appState.notificationScheduleRevision) {
            await viewModel.refresh()
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                Task {
                    await viewModel.refresh()
                    if isHalqahMember { await halqahNotices.refreshState() }
                }
            }
        }
        .onDisappear {
            viewModel.stopAllPreviews()
        }
        .alert("Notifications are off", isPresented: $zikrReminders.permissionDenied) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("To receive zikr reminders, please allow notifications for Darul Irfan in iOS Settings.")
        }
        .alert("Notifications are off", isPresented: $liveAlertsDenied) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("To be told when Daily Online Zikr goes live, please allow notifications for Darul Irfan in iOS Settings.")
        }
        .alert("Notifications are disabled", isPresented: $officialAlertsDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow notifications in iOS Settings to receive official live alerts.")
        }
    }

    /// The reminders and notices gathered here from elsewhere, read again
    /// each time the screen shows (a program's reminder may have been
    /// cancelled on its page meanwhile).
    private func loadGathered() async {
        zikrReminders.load()
        isHalqahMember = MemberGroupService.hasSavedSession
        if isHalqahMember {
            // Registers the phone when the switch is turned on, as the
            // Halqah page does.
            if halqahNotices.platform == nil { halqahNotices.platform = dependencies.officialPlatform }
            await halqahNotices.refreshState()
        }
        let events = (try? await dependencies.eventsRepository.events()) ?? []
        eventsWithReminders = EventReminderList.upcomingWithReminders(in: events)
    }

    // MARK: - Permission

    private var permissionSection: some View {
        Section {
            HStack(spacing: DISpacing.sm) {
                permissionIcon
                permissionText
                    .foregroundStyle(DIColor.textPrimary)
                Spacer(minLength: 0)
            }
            .listRowBackground(DIColor.surface)

            switch viewModel.permission {
            case .notDetermined:
                Button {
                    Task {
                        await viewModel.requestPermission()
                        // Alerts added before permission was given were
                        // rejected, so schedule them now and show the count.
                        if viewModel.permission == .authorized {
                            await appState.refreshScheduledNotificationsAndWidgets()
                            await viewModel.refresh()
                        }
                    }
                } label: {
                    HStack {
                        Text("Allow Notifications")
                        Spacer()
                        if viewModel.isRequestingPermission {
                            ProgressView()
                        }
                    }
                }
                .buttonStyle(DISecondaryButtonStyle())
                .disabled(viewModel.isRequestingPermission)
                .foregroundStyle(DIColor.actionForeground)
                .listRowBackground(DIColor.surface)
                .accessibilityIdentifier("notifications-allow")
            case .denied:
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    Label("Open Settings to Allow Notifications", systemImage: "gear")
                }
                .buttonStyle(DISecondaryButtonStyle())
                .foregroundStyle(DIColor.actionForeground)
                .listRowBackground(DIColor.surface)
            case .authorized, .unknown:
                EmptyView()
            }
        } header: {
            SettingsSectionHeader(titleKey: "Permission", systemImage: "checkmark.shield.fill")
        } footer: {
            permissionFooter
                .diInterfaceFont(.footnote)
                .foregroundStyle(DIColor.textMuted)
        }
    }

    private var permissionIcon: some View {
        Group {
            switch viewModel.permission {
            case .authorized:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(DIColor.actionForeground)
            case .denied:
                Image(systemName: "bell.slash.fill")
                    .foregroundStyle(DIColor.danger)
            case .notDetermined, .unknown:
                Image(systemName: "bell")
                    .foregroundStyle(DIColor.textMuted)
            }
        }
        .accessibilityHidden(true)
    }

    private var permissionText: Text {
        switch viewModel.permission {
        case .authorized:
            return Text("Notifications are allowed")
        case .denied:
            return Text("Notifications are turned off")
        case .notDetermined:
            return Text("Permission has not been requested yet")
        case .unknown:
            return Text("Checking notification permission")
        }
    }

    @ViewBuilder
    private var permissionFooter: some View {
        switch viewModel.permission {
        case .authorized:
            if let count = viewModel.pendingCount {
                Text("\(count) alerts are currently scheduled on this device. Open the app now and then to keep the schedule fresh.")
            } else {
                Text("Alerts are scheduled locally on this device.")
            }
        case .denied:
            Text("Prayer alerts stay silent until notifications are allowed in the Settings app.")
        case .notDetermined, .unknown:
            Text("Darul Irfan uses notifications only for prayer alerts and the reminders you set.")
        }
    }

    // MARK: - Per-prayer styles

    private var alertStylesSection: some View {
        Section {
            ForEach(Prayer.allCases) { prayer in
                NotificationChoiceRow(
                    title: Text(LocalizedStringKey(prayer.englishName)),
                    value: Text(LocalizedStringKey(styleBinding(for: prayer).wrappedValue.englishName)),
                    selection: styleBinding(for: prayer)
                ) {
                    ForEach(PrayerAlertStyle.allCases) { style in
                        Text(LocalizedStringKey(style.englishName)).tag(style)
                    }
                }
            }
        } header: {
            SettingsSectionHeader(titleKey: "Prayer Alerts", systemImage: "bell.badge.fill")
        } footer: {
            Text("Silent shows a banner without sound. Azan Clip plays the opening of the azan with the alert.")
                .diInterfaceFont(.footnote)
                .foregroundStyle(DIColor.textMuted)
        }
    }

    private func styleBinding(for prayer: Prayer) -> Binding<PrayerAlertStyle> {
        SettingsBinding.value(
            in: appState,
            get: { $0.prayerNotifications.style(for: prayer) },
            set: { settings, style in settings.prayerNotifications.styles[prayer] = style }
        )
    }

    // MARK: - Pre-prayer reminder

    private var preReminderSection: some View {
        Section {
            NotificationChoiceRow(
                title: Text("Remind Me Before Each Prayer"),
                value: reminderLabel(preReminderBinding.wrappedValue),
                selection: preReminderBinding
            ) {
                ForEach(PrePrayerReminder.allCases) { reminder in
                    reminderLabel(reminder).tag(reminder)
                }
            }
        } header: {
            SettingsSectionHeader(titleKey: "Pre-Prayer Reminder", systemImage: "clock.badge")
        } footer: {
            Text("A gentle heads-up before Fajr, Dhuhr, Asr, Maghrib and Isha.")
                .diInterfaceFont(.footnote)
                .foregroundStyle(DIColor.textMuted)
        }
    }

    private func reminderLabel(_ reminder: PrePrayerReminder) -> Text {
        if reminder == .off {
            return Text("Off")
        }
        return Text("\(reminder.rawValue) minutes before")
    }

    private var preReminderBinding: Binding<PrePrayerReminder> {
        SettingsBinding.value(
            in: appState,
            get: { $0.prayerNotifications.preReminder(for: .fajr) },
            set: { settings, reminder in
                for prayer in Prayer.obligatory {
                    settings.prayerNotifications.preReminders[prayer] = reminder
                }
            }
        )
    }

    // MARK: - Iqamah

    private var iqamahSection: some View {
        Section {
            ForEach(Prayer.obligatory, id: \.self) { prayer in
                NotificationChoiceRow(
                    title: Text(LocalizedStringKey(prayer.englishName)),
                    value: iqamahLabel(iqamahBinding(for: prayer).wrappedValue),
                    selection: iqamahBinding(for: prayer)
                ) {
                    ForEach(PrayerNotificationPreferences.iqamahGapChoices, id: \.self) { minutes in
                        iqamahLabel(minutes).tag(minutes)
                    }
                }
            }
        } header: {
            SettingsSectionHeader(titleKey: "Iqamah Reminders", systemImage: "person.2.fill")
        } footer: {
            Text("Set the time from azan to iqamah. Reminders arrive five minutes before iqamah, or at iqamah for a five-minute gap, even if the azan alert is off.")
                .diInterfaceFont(.footnote)
                .foregroundStyle(DIColor.textMuted)
        }
    }

    private func iqamahLabel(_ minutes: Int) -> Text {
        minutes == 0 ? Text("Off") : Text("\(minutes) minutes after azan")
    }

    private func iqamahBinding(for prayer: Prayer) -> Binding<Int> {
        SettingsBinding.value(
            in: appState,
            get: { $0.prayerNotifications.iqamahGap(for: prayer) },
            set: { settings, minutes in
                var gaps = settings.prayerNotifications.iqamahGaps ?? [:]
                gaps[prayer] = minutes == 0 ? nil : minutes
                settings.prayerNotifications.iqamahGaps = gaps.isEmpty ? nil : gaps
            }
        )
    }

    // MARK: - Zikr reminders

    /// Each official session's reminder ten minutes before, and Daily Zikr
    /// going live: the same settings as the Zikr tab's.
    private var zikrSection: some View {
        Section {
            ForEach(zikrReminders.sessions) { session in
                Toggle(isOn: Binding(
                    get: { zikrReminders.isOn(session) },
                    set: { on in Task {
                        await zikrReminders.set(on, for: session)
                        await viewModel.refresh()
                    } }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        // Daily Zikr's session as the Zikr tab's card names
                        // it: "Daily Online Zikr".
                        Text(verbatim: ZikrReminders.title(for: session, urdu: DIBrand.readsUrdu(locale)))
                            .foregroundStyle(DIColor.textPrimary)
                        Text("\(ZikrReminders.leadMinutes) minutes before")
                            .diInterfaceFont(.footnote)
                            .foregroundStyle(DIColor.textMuted)
                    }
                }
                .tint(DIColor.primary)
                .listRowBackground(DIColor.surface)
            }
            Toggle(isOn: Binding(
                get: { AlertSettingsRules.dailyZikrLiveIsOn(appState.settings) },
                set: { enabled in
                    Task {
                        let done = await OfficialAlertSwitches.setDailyZikrLive(enabled, dependencies: dependencies, appState: appState)
                        if !done { liveAlertsDenied = true }
                    }
                }
            )) {
                Text("Notify me when Daily Online Zikr goes live")
                    .foregroundStyle(DIColor.textPrimary)
            }
            .tint(DIColor.primary)
            .listRowBackground(DIColor.surface)
        } header: {
            SettingsSectionHeader(titleKey: "Zikr reminders", systemImage: "sparkles")
        }
    }

    // MARK: - Encouragement

    /// The check-ins and words of appreciation (`EncouragementCenter`). Each
    /// can be switched off, and one can be sent now to see how it comes.
    private var encouragementSection: some View {
        Section {
            encouragementSwitch(
                "Prayer check-ins",
                detail: "Asks before a prayer's time ends, if it is not yet marked.",
                isOn: SettingsBinding.value(
                    in: appState,
                    get: { $0.encouragement.prayerCheckIns },
                    set: { settings, on in settings.encouragement.prayerCheckIns = on }
                )
            )
            .accessibilityIdentifier("encouragement-prayer")
            encouragementSwitch(
                "Zikr check-in",
                detail: "Asks in the evening, if no Zikr is marked that day.",
                isOn: SettingsBinding.value(
                    in: appState,
                    get: { $0.encouragement.zikrCheckIn },
                    set: { settings, on in settings.encouragement.zikrCheckIn = on }
                )
            )
            .accessibilityIdentifier("encouragement-zikr")
            encouragementSwitch(
                "Next-day reminders",
                detail: "The next morning, about a prayer or the Zikr that may have been missed the day before.",
                isOn: SettingsBinding.value(
                    in: appState,
                    get: { $0.encouragement.makeUp },
                    set: { settings, on in settings.encouragement.makeUp = on }
                )
            )
            // Each part comes only while its check-in is on.
            .disabled(!appState.settings.encouragement.prayerCheckIns && !appState.settings.encouragement.zikrCheckIn)
            .accessibilityIdentifier("encouragement-makeup")
            encouragementSwitch(
                "Words of appreciation",
                detail: "When a day's prayers, Zikr or practices are all marked, and when such days come in a row.",
                isOn: SettingsBinding.value(
                    in: appState,
                    get: { $0.encouragement.appreciation },
                    set: { settings, on in settings.encouragement.appreciation = on }
                )
            )
            .accessibilityIdentifier("encouragement-praise")
            Button {
                Task {
                    encouragementSample = await EncouragementCenter.shared.sendOneNow(
                        dependencies: dependencies, settings: appState.settings
                    )
                    await viewModel.refresh()
                }
            } label: {
                Label("Send one now", systemImage: "paperplane.fill")
            }
            .buttonStyle(DISecondaryButtonStyle())
            .disabled(viewModel.permission != .authorized)
            .foregroundStyle(DIColor.actionForeground)
            .listRowBackground(DIColor.surface)
            .accessibilityIdentifier("encouragement-send-now")
            if let encouragementSample {
                encouragementSampleLine(encouragementSample)
                    .diInterfaceFont(.footnote)
                    .foregroundStyle(DIColor.textMuted)
                    .listRowBackground(DIColor.surface)
            }
        } header: {
            SettingsSectionHeader(titleKey: "Encouragement", systemImage: "heart.text.square.fill")
        } footer: {
            Text("Each carries an ayah of the Qur'an and can be answered from the notification itself. Your marks stay on this phone. Paused check-ins start again when you next mark a prayer.")
                .diInterfaceFont(.footnote)
                .foregroundStyle(DIColor.textMuted)
        }
    }

    private func encouragementSwitch(
        _ title: LocalizedStringKey, detail: LocalizedStringKey, isOn: Binding<Bool>
    ) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(DIColor.textPrimary)
                Text(detail)
                    .diInterfaceFont(.footnote)
                    .foregroundStyle(DIColor.textMuted)
            }
        }
        .tint(DIColor.primary)
        .listRowBackground(DIColor.surface)
    }

    private func encouragementSampleLine(_ sample: EncouragementCenter.Sample) -> Text {
        switch sample {
        case .prayer:
            return Text("A prayer check-in will arrive in about five seconds. Its buttons work: your answer marks the prayer.")
        case .zikr:
            return Text("A Zikr check-in will arrive in about five seconds. Its buttons work: your answer marks today's Zikr.")
        case .nothing:
            return Text("There is nothing to ask about yet. Choose your city for prayer times first.")
        }
    }

    // MARK: - Halqah

    /// The member's Halqah notices on this phone, shown while signed in to
    /// the private groups. The same switch as on the Halqah tab.
    @ViewBuilder
    private var halqahSection: some View {
        if isHalqahMember {
            Section {
                Toggle(isOn: Binding(
                    get: { halqahNotices.status == .on },
                    set: { on in Task { await halqahNotices.set(on) } }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Halqah notifications")
                            .foregroundStyle(DIColor.textPrimary)
                        Text("Posts, zikr and meetings from your Halqah, on this phone.")
                            .diInterfaceFont(.footnote)
                            .foregroundStyle(DIColor.textMuted)
                    }
                }
                .tint(DIColor.primary)
                .disabled(halqahNotices.isChanging)
                .listRowBackground(DIColor.surface)
                if halqahNotices.status == .blocked {
                    Text("Notifications are off for Darul Irfan. Allow them in iOS Settings to receive Halqah notifications.")
                        .diInterfaceFont(.footnote)
                        .foregroundStyle(DIColor.textMuted)
                        .listRowBackground(DIColor.surface)
                }
            } header: {
                SettingsSectionHeader(titleKey: "Halqah", systemImage: "person.3.fill")
            }
        }
    }

    // MARK: - Official alerts

    /// The official live and update alerts and their topics. Daily Zikr
    /// going live, the live zikr topic, is switched with the zikr reminders
    /// above.
    private var officialAlertsSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { appState.settings.push.isEnabled },
                set: { enabled in
                    Task {
                        let done = await OfficialAlertSwitches.setOfficialAlerts(enabled, dependencies: dependencies, appState: appState)
                        if !done { officialAlertsDenied = true }
                    }
                }
            )) {
                Text("Official live and update alerts")
                    .foregroundStyle(DIColor.textPrimary)
            }
            .tint(DIColor.primary)
            .listRowBackground(DIColor.surface)
            if appState.settings.push.isEnabled {
                topicToggle("Broadcasts", topic: .broadcasts)
                topicToggle("Announcements", topic: .announcements)
                topicToggle("Events", topic: .events)
            }
        } header: {
            SettingsSectionHeader(titleKey: "Official Alerts", systemImage: "dot.radiowaves.left.and.right")
        } footer: {
            Text("When enabled, a random installation identifier and Apple push token are registered. No account, precise location, prayer history, or reading activity is sent.")
                .diInterfaceFont(.footnote)
                .foregroundStyle(DIColor.textMuted)
        }
    }

    /// `LocalizedStringKey`, so the topic names come from the catalogue.
    private func topicToggle(_ title: LocalizedStringKey, topic: PushTopic) -> some View {
        Toggle(isOn: Binding(
            get: { appState.settings.push.topics.contains(topic) },
            set: { enabled in Task { await OfficialAlertSwitches.setTopic(topic, enabled, appState: appState) } }
        )) {
            Text(title)
                .foregroundStyle(DIColor.textPrimary)
        }
        .tint(DIColor.primary)
        .listRowBackground(DIColor.surface)
    }

    // MARK: - Event reminders

    /// The programs with a reminder set, each opening its page, where the
    /// reminder is cancelled.
    @ViewBuilder
    private var eventRemindersSection: some View {
        if !eventsWithReminders.isEmpty {
            Section {
                ForEach(eventsWithReminders) { event in
                    NavigationLink {
                        EventDetailView(event: event, notifications: dependencies.notifications)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: eventTitle(event))
                                .foregroundStyle(DIColor.textPrimary)
                            if let start = event.startDate {
                                Text(verbatim: CommunityEvent.dayText(start, .abbreviated))
                                    .diInterfaceFont(.footnote)
                                    .foregroundStyle(DIColor.textMuted)
                            }
                        }
                    }
                    .listRowBackground(DIColor.surface)
                }
            } header: {
                SettingsSectionHeader(titleKey: "Event reminders", systemImage: "calendar")
            }
        }
    }

    private func eventTitle(_ event: CommunityEvent) -> String {
        if DIBrand.readsUrdu(locale), let urdu = event.titleUrdu, !urdu.isEmpty { return urdu }
        return event.title
    }

    // MARK: - Test reminder

    /// Proves the whole path - permission, delivery, sound - in a few
    /// seconds, rather than leaving someone to wait for the next prayer to
    /// find out alerts were never going to arrive.
    private var testReminderSection: some View {
        Section {
            Button {
                Task { await viewModel.sendTestReminder() }
            } label: {
                Label("Send a test reminder", systemImage: "bell.and.waves.left.and.right")
            }
            .buttonStyle(DISecondaryButtonStyle())
            .disabled(viewModel.permission != .authorized)
            .foregroundStyle(DIColor.actionForeground)
            .listRowBackground(DIColor.surface)
            if viewModel.testReminderSent {
                Text("A test reminder will arrive in about five seconds. Lock the phone or leave the app to see it as you would a prayer alert.")
                    .diInterfaceFont(.footnote)
                    .foregroundStyle(DIColor.textMuted)
                    .listRowBackground(DIColor.surface)
            }
        } header: {
            SettingsSectionHeader(titleKey: "Check Alerts", systemImage: "checkmark.bubble.fill")
        }
    }

    // MARK: - Sound

    private var soundSection: some View {
        Section {
            Button {
                viewModel.previewAlertSound()
            } label: {
                Label("Preview Alert Sound", systemImage: "speaker.wave.2.fill")
            }
            .buttonStyle(DISecondaryButtonStyle())
            .foregroundStyle(DIColor.actionForeground)
            .listRowBackground(DIColor.surface)

            if viewModel.chimeUnavailable {
                Text("The chime preview could not be played right now.")
                    .diInterfaceFont(.footnote)
                    .foregroundStyle(DIColor.textMuted)
                    .listRowBackground(DIColor.surface)
            }

            if viewModel.hasFullAzan {
                Button {
                    viewModel.toggleFullAzan(resource: NotificationSettingsViewModel.fullAzanResource)
                } label: {
                    if viewModel.playingAzanResource == NotificationSettingsViewModel.fullAzanResource {
                        Label("Stop Azan", systemImage: "stop.fill")
                    } else {
                        Label("Play Full Azan", systemImage: "play.fill")
                    }
                }
                .buttonStyle(DISecondaryButtonStyle())
                .foregroundStyle(DIColor.actionForeground)
                .listRowBackground(DIColor.surface)
            }

            if viewModel.hasFajrAzan {
                Button {
                    viewModel.toggleFullAzan(resource: NotificationSettingsViewModel.fajrAzanResource)
                } label: {
                    if viewModel.playingAzanResource == NotificationSettingsViewModel.fajrAzanResource {
                        Label("Stop Azan", systemImage: "stop.fill")
                    } else {
                        Label("Play Fajr Azan", systemImage: "play.fill")
                    }
                }
                .buttonStyle(DISecondaryButtonStyle())
                .foregroundStyle(DIColor.actionForeground)
                .listRowBackground(DIColor.surface)
            }

            if viewModel.azanUnavailable {
                Text("The azan could not be played right now.")
                    .diInterfaceFont(.footnote)
                    .foregroundStyle(DIColor.textMuted)
                    .listRowBackground(DIColor.surface)
            }
        } header: {
            SettingsSectionHeader(titleKey: "Sound", systemImage: "speaker.wave.2.fill")
        } footer: {
            Text("Alerts play a short azan clip so they stay within the iOS notification sound limit. The full azan can be played here inside the app.")
                .diInterfaceFont(.footnote)
                .foregroundStyle(DIColor.textMuted)
        }
    }
}

// MARK: - ViewModel

@Observable
@MainActor
final class NotificationSettingsViewModel {
    enum PermissionState {
        case unknown
        case notDetermined
        case denied
        case authorized
    }

    /// Bundle resource names of the licensed full azan recordings
    /// (see Resources/Audio/README.md for sources and licenses).
    static let fullAzanResource = "azan-full"
    static let fajrAzanResource = "azan-fajr-full"

    private let notifications: any NotificationScheduling
    private var chimePlayer: AVAudioPlayer?
    private var azanPlayer: AVAudioPlayer?
    private let azanPlaybackDelegate = AzanPlaybackDelegate()
    private let chimePlaybackDelegate = AzanPlaybackDelegate()

    private(set) var permission: PermissionState = .unknown
    private(set) var pendingCount: Int?
    private(set) var isRequestingPermission = false
    private(set) var chimeUnavailable = false
    private(set) var azanUnavailable = false
    /// Resource name of the full azan currently playing, if any.
    private(set) var playingAzanResource: String?
    private(set) var testReminderSent = false

    /// Whether the bundled full azan recordings are present; the playback
    /// rows are hidden when the assets are missing.
    let hasFullAzan = Bundle.main.url(forResource: "azan-full", withExtension: "mp3") != nil
    let hasFajrAzan = Bundle.main.url(forResource: "azan-fajr-full", withExtension: "mp3") != nil

    init(notifications: any NotificationScheduling) {
        self.notifications = notifications
        azanPlaybackDelegate.onFinish = { [weak self] completedPlayer, successful in
            Task { @MainActor in
                self?.azanPlaybackDidFinish(completedPlayer, successful: successful)
            }
        }
        chimePlaybackDelegate.onFinish = { [weak self] completedPlayer, successful in
            Task { @MainActor in
                guard let self, self.chimePlayer === completedPlayer else { return }
                self.chimePlayer = nil
                self.chimeUnavailable = !successful
            }
        }
    }

    /// Reads the system authorization status directly because
    /// `NotificationScheduling` exposes only a request call; this keeps the
    /// keystone protocol untouched.
    func refresh() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            permission = .notDetermined
        case .denied:
            permission = .denied
        case .authorized, .provisional, .ephemeral:
            permission = .authorized
        @unknown default:
            permission = .unknown
        }
        if permission == .authorized {
            pendingCount = await notifications.pendingCount()
        } else {
            pendingCount = nil
        }
    }

    func requestPermission() async {
        guard !isRequestingPermission else { return }
        isRequestingPermission = true
        _ = await notifications.requestPermission()
        isRequestingPermission = false
        await refresh()
    }

    func sendTestReminder() async {
        await notifications.scheduleReminder(
            id: "test-reminder",
            title: String(localized: "Test reminder"),
            body: String(localized: "Prayer alerts from Darul Irfan will arrive like this."),
            at: Date().addingTimeInterval(5)
        )
        testReminderSent = true
        await refresh()
    }

    /// Plays the bundled short azan clip once, in-app, so the user can hear
    /// what the Azan Clip alert style sounds like. Mirrors the lookup order
    /// used by `NotificationScheduler`: `azan-short.caf` first, then the
    /// original `prayer-chime.wav`.
    func previewAlertSound() {
        stopAllPreviews()
        chimeUnavailable = false
        let clipURL = Bundle.main.url(forResource: "azan-short", withExtension: "caf")
            ?? Bundle.main.url(forResource: "prayer-chime", withExtension: "wav")
        guard let url = clipURL else {
            chimeUnavailable = true
            return
        }
        do {
            // Same reason as the full azan: claim the playback session so the
            // preview is audible with the ringer switch on and is not cut short.
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try? AVAudioSession.sharedInstance().setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = chimePlaybackDelegate
            player.prepareToPlay()
            if player.play() {
                chimePlayer = player
            } else {
                chimeUnavailable = true
            }
        } catch {
            chimeUnavailable = true
        }
    }

    /// Starts in-app playback of a bundled full azan recording
    /// (`Self.fullAzanResource` or `Self.fajrAzanResource`), or stops it when
    /// the same recording is already playing.
    func toggleFullAzan(resource: String) {
        azanUnavailable = false
        if playingAzanResource == resource {
            stopFullAzan()
            return
        }
        stopAllPreviews()
        guard let url = Bundle.main.url(forResource: resource, withExtension: "mp3") else {
            azanUnavailable = true
            return
        }
        do {
            // The azan must own the audio session for its full duration. Without
            // this the player runs in the default (ambient) session: it is
            // silenced by the ringer switch and is cut short as soon as anything
            // else touches the session — which truncated playback a few seconds
            // in, right after "Allahu Akbar".
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try? AVAudioSession.sharedInstance().setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = azanPlaybackDelegate
            player.prepareToPlay()
            if player.play() {
                azanPlayer = player
                playingAzanResource = resource
            } else {
                azanUnavailable = true
            }
        } catch {
            azanUnavailable = true
        }
    }

    /// A single preview may play at a time; leaving this screen stops both kinds.
    func stopAllPreviews() {
        chimePlayer?.stop()
        chimePlayer = nil
        stopFullAzan()
    }

    /// Stops any full azan playback.
    func stopFullAzan() {
        azanPlayer?.stop()
        azanPlayer = nil
        playingAzanResource = nil
    }

    private func azanPlaybackDidFinish(_ completedPlayer: AVAudioPlayer, successful: Bool) {
        guard azanPlayer === completedPlayer else { return }
        azanUnavailable = !successful
        azanPlayer = nil
        playingAzanResource = nil
    }
}

// MARK: - Playback finish bridge

/// Small `NSObject` bridge so the view model can reset its playback state
/// when a full azan recording finishes (`AVAudioPlayerDelegate` requires an
/// `NSObject` conformer). The callback hops to the main actor in the owner.
private final class AzanPlaybackDelegate: NSObject, AVAudioPlayerDelegate {
    var onFinish: ((AVAudioPlayer, Bool) -> Void)?

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        onFinish?(player, flag)
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        onFinish?(player, false)
    }
}


/// A raised menu with its setting name included for VoiceOver. Long labels
/// move below the title rather than truncating the selected value.
private struct NotificationChoiceRow<Selection: Hashable, Options: View>: View {
    let title: Text
    let value: Text
    @Binding var selection: Selection
    let options: Options

    init(title: Text, value: Text, selection: Binding<Selection>, @ViewBuilder options: () -> Options) {
        self.title = title
        self.value = value
        self._selection = selection
        self.options = options()
    }

    private var menu: some View {
        Menu {
            Picker(selection: $selection) { options } label: { title }
        } label: {
            HStack(spacing: 8) {
                value.fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.up.chevron.down").imageScale(.small).accessibilityHidden(true)
            }
        }
        .buttonStyle(DICompactButtonStyle(minimumHeight: 48))
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                title.fixedSize()
                Spacer(minLength: 0)
                menu.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                title.fixedSize(horizontal: false, vertical: true)
                menu
            }
        }
        .diInterfaceFont(.body)
        .foregroundStyle(DIColor.textPrimary)
        .padding(.vertical, 4)
        .listRowBackground(DIColor.surface)
    }
}
