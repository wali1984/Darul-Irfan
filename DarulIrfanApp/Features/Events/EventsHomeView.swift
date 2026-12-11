import SwiftUI

/// Events & Dar-ul-Irfan as a page of its own: the centre's card, then the
/// programmes. Discover › Silsila shows the same card and `EventsSection`,
/// with the Silsila's pages between them.
@MainActor
struct EventsHomeView: View {
    @State private var viewModel: EventsHomeViewModel
    private let dependencies: AppDependencies
    private let appState: AppState
    /// Opens the programme a link names. Only Discover's copy does, so this
    /// page does not take it as well.
    private let followsLinks: Bool

    init(dependencies: AppDependencies, appState: AppState, followsLinks: Bool = false) {
        self.dependencies = dependencies
        self.appState = appState
        self.followsLinks = followsLinks
        _viewModel = State(initialValue: EventsHomeViewModel(eventsRepository: dependencies.eventsRepository))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.md) {
                DarulIrfanCentreCard(viewModel: viewModel, appState: appState)
                EventsSection(viewModel: viewModel, dependencies: dependencies, appState: appState, followsLinks: followsLinks)
            }
            .padding(DISpacing.md)
            .diResponsiveWidth()
        }
        .diPageHeading("Events & Dar-ul-Irfan")
        .diScreenBackground()
        .refreshable { await viewModel.load() }
    }
}

// MARK: - Section

/// The programmes of Discover › Silsila (the section named Events until
/// December 2026): those to come and the regular ones, and the past
/// programmes folded into one row. The Dar-ul-Irfan card, which sat between
/// them, is at the top of the section (`DarulIrfanCentreCard`; owner,
/// 2026-12-08: "The center Widget (under Events) needs to be on top"). The
/// announcements moved to Updates.
@MainActor
struct EventsSection: View {
    let viewModel: EventsHomeViewModel
    let dependencies: AppDependencies
    let appState: AppState
    var followsLinks = false
    /// A programme a notification or a link named, opened over the page.
    @State private var linkedEvent: CommunityEvent? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: DISpacing.md) {
            if viewModel.failed {
                VStack(alignment: .leading, spacing: DISpacing.sm) {
                    Text("Programmes could not be loaded. Please try again.")
                        .foregroundStyle(DIColor.textPrimary)
                    Button("Try again") { Task { await viewModel.load() } }
                        .buttonStyle(DISecondaryButtonStyle())
                        .disabled(viewModel.loading)
                }
                .padding(DISpacing.md)
                .diGlassPanel(cornerRadius: 24)
            }
            if !viewModel.isLoaded && !viewModel.failed {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(DISpacing.xl)
            } else if viewModel.isLoaded {
                programmes
                if !viewModel.past.isEmpty {
                    NavigationLink {
                        PastProgrammesView(events: viewModel.past, notifications: dependencies.notifications)
                    } label: {
                        DiscoverLinkRow(
                            systemImage: "clock.arrow.circlepath",
                            title: Text("Past programmes (\(viewModel.past.count))"),
                            subtitle: Text("Newest first")
                        )
                    }
                    .buttonStyle(DIPressableStyle())
                    .diAppear(delay: 0.12)
                }
            }
        }
        .task {
            if !viewModel.isLoaded { await viewModel.load() }
        }
        // The programmes feed brought programmes or the site's lines
        // (pw/PROGRAMMES_FEED_CONTRACT.md): the lists are read again.
        .onChange(of: ProgrammesFeedLibrary.shared.answersTaken) { _, _ in
            Task { await viewModel.load() }
        }
        .onAppear(perform: openLinkedEvent)
        .onChange(of: viewModel.isLoaded) { _, _ in openLinkedEvent() }
        .onChange(of: DeepLinkRouter.shared.requestCount) { _, _ in openLinkedEvent() }
        .navigationDestination(isPresented: Binding(
            get: { linkedEvent != nil },
            set: { if !$0 { linkedEvent = nil } }
        )) {
            if let linkedEvent {
                EventDetailView(event: linkedEvent, notifications: dependencies.notifications)
            }
        }
    }

    @ViewBuilder
    private var programmes: some View {
        if viewModel.upcoming.isEmpty && viewModel.regular.isEmpty {
            DIEmptyState(
                systemImage: "calendar",
                titleKey: "No events right now",
                messageKey: "Programs at Dar-ul-Irfan will appear here automatically when they are announced."
            )
            .diGlassPanel(cornerRadius: 24)
            .diAppear()
        } else {
            if !viewModel.upcoming.isEmpty {
                DiscoverSectionLabel(key: "Upcoming programmes")
                ProgrammeList(
                    events: viewModel.upcoming,
                    notifications: dependencies.notifications,
                    language: appState.settings.language
                )
                .diAppear()
            }
            if !viewModel.regular.isEmpty {
                DiscoverSectionLabel(key: "Regular programmes")
                ProgrammeList(
                    events: viewModel.regular,
                    notifications: dependencies.notifications,
                    language: appState.settings.language
                )
                .diAppear(delay: 0.04)
            }
        }
    }

    /// A link to one programme ("darulirfan://events/<id>") opens it once
    /// the programmes are loaded.
    private func openLinkedEvent() {
        guard followsLinks, viewModel.isLoaded,
              let id = DeepLinkRouter.shared.take(\.eventID) else { return }
        linkedEvent = viewModel.allEvents.first { $0.id == id }
    }
}

// MARK: - Programmes

/// Programmes in one glass list, each row opening its details.
private struct ProgrammeList: View {
    let events: [CommunityEvent]
    let notifications: any NotificationScheduling
    let language: AppLanguage

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                if index > 0 {
                    Divider()
                        .overlay(DIColor.primary.opacity(0.08))
                        .padding(.leading, 62)
                }
                NavigationLink {
                    EventDetailView(event: event, notifications: notifications)
                } label: {
                    ProgrammeRow(event: event, language: language)
                }
                .buttonStyle(DIPressableStyle())
            }
        }
        .padding(6)
        .diGlassPanel(cornerRadius: 24)
    }
}

/// One programme: an emerald orb with its kind's glyph, its name in the
/// app's language, its dates when it has them, and a chevron.
private struct ProgrammeRow: View {
    let event: CommunityEvent
    let language: AppLanguage

    private var title: String {
        if language.contentLanguageCode == "ur", let urdu = event.titleUrdu, !urdu.isEmpty {
            return urdu
        }
        return event.title
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: event.kind.eventSymbolName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DiscoverStyle.orbInk(gold: false))
                .frame(width: 38, height: 38)
                .background(Circle().fill(DiscoverStyle.orb(gold: false)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .diInterfaceFont(.subheadline, weight: .bold)
                    .foregroundStyle(DIColor.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if event.startDate != nil {
                    EventDatesLine(event: event, isPast: false)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward")
                .diInterfaceFont(.caption, weight: .bold)
                .foregroundStyle(DIColor.textMuted)
                .accessibilityHidden(true)
        }
        .padding(12)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A programme's day or days. Approximate dates are not shown before the
/// programme, only "Dates announced by Dar-ul-Irfan".
private struct EventDatesLine: View {
    @Environment(\.locale) private var locale
    let event: CommunityEvent
    /// A programme that has taken place shows its date, which approximate
    /// dates otherwise hide.
    var isPast = false

    var body: some View {
        if let start = event.startDate, !event.datesAreApproximate || isPast {
            if let end = event.endDate, end > start {
                Label {
                    Text("\(CommunityEvent.dayText(start, .abbreviated, locale: locale)) – \(CommunityEvent.dayText(end, .abbreviated, locale: locale))")
                } icon: {
                    Image(systemName: "calendar")
                }
                .diInterfaceFont(.caption, weight: .semibold)
                .foregroundStyle(DIColor.primary)
            } else {
                Label {
                    Text(CommunityEvent.dayText(start, .abbreviated, locale: locale))
                } icon: {
                    Image(systemName: "calendar")
                }
                .diInterfaceFont(.caption, weight: .semibold)
                .foregroundStyle(DIColor.primary)
            }
        } else {
            Text("Dates announced by Dar-ul-Irfan")
                .diInterfaceFont(.caption)
                .italic()
                .foregroundStyle(DIColor.textMuted)
        }
    }
}

// MARK: - Past programmes

/// The programmes that have taken place, newest first, folded behind one
/// row under the programmes.
private struct PastProgrammesView: View {
    let events: [CommunityEvent]
    let notifications: any NotificationScheduling

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: DISpacing.md) {
                ForEach(events) { event in
                    NavigationLink {
                        EventDetailView(event: event, notifications: notifications)
                    } label: {
                        EventRowCard(event: event, isPast: true)
                    }
                    .buttonStyle(DIPressableStyle())
                }
            }
            .padding(DISpacing.md)
            .diResponsiveWidth()
        }
        .diScreenBackground()
        .navigationTitle("Past programmes")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One past programme in full: its kind, title, venue and dates.
private struct EventRowCard: View {
    @Environment(\.locale) private var locale
    let event: CommunityEvent
    var isPast = false

    private var urduTitle: String? {
        guard locale.language.languageCode?.identifier == "ur",
              let title = event.titleUrdu, !title.isEmpty else { return nil }
        return title
    }

    var body: some View {
        DIElevatedCard(glow: event.kind.eventTint.opacity(0.7)) {
            HStack(alignment: .top, spacing: DISpacing.md) {
                ZStack {
                    Circle()
                        .fill(event.kind.eventTint.opacity(0.14))
                        .frame(width: 46, height: 46)
                    Image(systemName: event.kind.eventSymbolName)
                        .diInterfaceFont(.title3)
                        .foregroundStyle(event.kind.eventTint)
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DISpacing.xs) {
                    DIPillBadge(text: event.kind.eventDisplayName, color: event.kind.eventTint)
                    Text(verbatim: urduTitle ?? event.title)
                        .font(urduTitle == nil ? DIFont.subheading : DIFont.urduBody())
                        .diWholeInk()
                        .foregroundStyle(DIColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let venue = event.venue {
                        Label {
                            Text(LocalizedStringKey(venue))
                        } icon: {
                            Image(systemName: "mappin.and.ellipse")
                        }
                        .diInterfaceFont(.caption)
                        .foregroundStyle(DIColor.textMuted)
                    }
                    EventDatesLine(event: event, isPast: isPast)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .diInterfaceFont(.footnote)
                    .foregroundStyle(DIColor.textMuted)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Dar-ul-Irfan

/// The centre's card for the top of Discover › Silsila. The place is in the
/// app's own bundle, so the card is there as soon as the section is, whether
/// or not the programmes have loaded.
@MainActor
struct DarulIrfanCentreCard: View {
    let viewModel: EventsHomeViewModel
    let appState: AppState

    var body: some View {
        if let place = viewModel.place {
            DarulIrfanHeroCard(place: place, appState: appState)
                .diAppear()
        }
    }
}

/// The centre, on the same card as the top of More (owner, 11 December
/// 2026): the painting of the Markaz for the prayer of the moment, the
/// Silsila's seal at its foot, then the centre's name and address, and Directions, Call and Email. The name opens the full card,
/// with the map and the number and address to copy.
private struct DarulIrfanHeroCard: View {
    let place: DarulIrfanPlace
    let appState: AppState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL
    @State private var linkFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            NavigationLink {
                DarulIrfanPlacePage(place: place)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    painting
                    HStack(alignment: .center, spacing: 12) {
                        header
                            .frame(maxWidth: .infinity, alignment: .leading)
                        DILivingSealMark(diameter: 62)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, -6)
                }
            }
            .buttonStyle(DIPressableStyle())
            .accessibilityHint(Text("Map showing the location of Dar-ul-Irfan"))
            .accessibilityIdentifier("discover-centre")
            let actionsLayout = dynamicTypeSize >= .xxLarge
                ? AnyLayout(VStackLayout(spacing: 10))
                : AnyLayout(HStackLayout(spacing: 10))
            actionsLayout {
                if let url = place.directionsURL {
                    Button { open(url) } label: { pill("Directions", gold: true) }
                }
                if let url = place.phoneURL {
                    Button { open(url) } label: { pill("Call", gold: false) }
                }
                if let url = place.emailURL {
                    Button { open(url) } label: { pill("Email", gold: false) }
                }
            }
            .buttonStyle(DIPressableStyle())
            .padding(.horizontal, 18)
        }
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .diGlassPanel(cornerRadius: 26)
        .alert("Unable to open link", isPresented: $linkFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("No app could open this link. Please check that a suitable app is installed.")
        }
    }

    private func open(_ url: URL) {
        openURL(url) { accepted in linkFailed = !accepted }
    }

    /// The painting of the Markaz, changing with the prayer, as on More.
    private var painting: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let period = PrayerTheme.scenePeriod(
                at: AppClock.shifted(context.date),
                place: appState.activePlace,
                preferences: appState.settings.calculation,
                dark: colorScheme == .dark
            )
            TodayMarkazPainting(period: period)
                .frame(maxWidth: .infinity)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.22),
                            .init(color: .black, location: 0.78),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .top, endPoint: .bottom)
                )
                .id(period)
                .transition(.opacity)
                .animation(.easeInOut(duration: 1.2), value: period)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            DiscoverCaption(key: "The centre", color: DiscoverStyle.goldInk)
            HStack(spacing: 6) {
                Text(LocalizedStringKey(place.name))
                    .diInterfaceFont(.title2, weight: .heavy)
                    .foregroundStyle(DIColor.textPrimary)
                Image(systemName: "chevron.forward")
                    .diInterfaceFont(.footnote, weight: .bold)
                    .foregroundStyle(DIColor.textMuted)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(place.addressLines.indices, id: \.self) { index in
                    Text(LocalizedStringKey(place.addressLines[index]))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .diInterfaceFont(.subheadline, weight: .medium)
            .foregroundStyle(DIColor.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func pill(_ title: LocalizedStringKey, gold: Bool) -> some View {
        Text(title)
            .diInterfaceFont(.subheadline, weight: .bold)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, DISpacing.sm)
            .padding(.vertical, DISpacing.sm)
            .foregroundStyle(gold ? Color(hex: 0x064B34) : DIColor.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(
                Capsule().fill(gold ? AnyShapeStyle(DiscoverStyle.goldButton) : AnyShapeStyle(DIColor.primary.opacity(0.10)))
            )
            .overlay(
                Capsule().stroke(DiscoverStyle.goldInk.opacity(gold ? 0 : 0.45), lineWidth: 1)
            )
    }
}

/// The full Dar-ul-Irfan card, with its map, behind the hero card's name.
private struct DarulIrfanPlacePage: View {
    let place: DarulIrfanPlace

    var body: some View {
        ScrollView {
            DarulIrfanCardView(place: place)
                .padding(DISpacing.md)
                .diResponsiveWidth()
        }
        .diScreenBackground()
        .navigationTitle("Dar-ul-Irfan")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension DarulIrfanPlace {
    /// Directions in Apple Maps, when the place has coordinates.
    var directionsURL: URL? {
        guard let latitude, let longitude else { return nil }
        return URL(string: "https://maps.apple.com/?daddr=\(latitude),\(longitude)")
    }

    /// A tel: link from the phone number's digits.
    var phoneURL: URL? {
        guard let phone else { return nil }
        let allowed = Set("+0123456789")
        let digits = String(phone.filter { allowed.contains($0) })
        guard !digits.isEmpty else { return nil }
        return URL(string: "tel:\(digits)")
    }

    var emailURL: URL? {
        guard let email else { return nil }
        return URL(string: "mailto:\(email)")
    }
}
