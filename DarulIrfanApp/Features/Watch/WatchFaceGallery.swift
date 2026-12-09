import SwiftUI
import ClockKit

// Settings › Widgets › Apple Watch faces.
//
// Apple Watch has no faces made by apps, and no app can put a face on a
// watch or into Apple's Face Gallery (Docs/APPLE_WATCH_FACES.md). What an
// app may do is three things, and this page is where a person finds them:
// its own dial inside the Watch app, its complications in the places of
// Apple's faces, and a finished set-up of one of Apple's faces as a file
// the person adds with one tap. The files are made once, on a real watch,
// and put in Resources/WatchFaces; a set-up whose file is not in the app
// shows its places to fill by hand and no button.

/// One of Apple's faces set up with Darul Irfan's complications.
struct WatchFaceSetup: Identifiable, Equatable {
    /// One place of the face and what goes in it.
    struct Slot: Identifiable, Equatable {
        /// Where on the face: a key of the string catalogue.
        var place: String
        /// What goes there. One of ours is a key of the string catalogue
        /// (the complication's own name); one of Apple's is Apple's name
        /// for it, shown as the watch shows it.
        var item: String
        var isOurs: Bool

        var id: String { place }
    }

    var id: String
    /// Apple's name for the face, shown as the watch shows it.
    var face: String
    /// What the set-up is for: a key of the string catalogue.
    var summary: String
    /// A face only Apple Watch Ultra has.
    var ultraOnly: Bool
    /// The set-up as a file ("<name>.watchface" in the app), once it has
    /// been made on a real watch.
    var fileName: String
    /// A set-up that cannot be made by hand from this page (the Photos face
    /// needs the seal's picture, which the file carries): listed only when
    /// its file is in the app.
    var needsFile: Bool
    var slots: [Slot]

    /// The file in the app, or nil while it has not been made.
    func fileURL(in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: fileName, withExtension: "watchface")
    }

    /// The names of the complications the Watch app offers
    /// (WatchWidgets: each one's `configurationDisplayName`).
    static let ourComplications = [
        "Next Prayer", "Prayer Countdown", "Silsila Seal", "Next Zikr",
        "Prayer and Zikr", "Hijri Date", "Today's Prayers"
    ]

    /// Apple's own complications the set-ups keep beside ours.
    static let appleComplications = ["Weather", "UV Index", "Battery", "Activity"]

    /// Modular Ultra: the large faces of Apple Watch Ultra. The seal sits in
    /// the middle, in "Prayer and Zikr"; the row above it is the app's own
    /// (the owner, 8 December 2026: on the Ultra, something important from
    /// the app in place of UV and Activity).
    static let modularUltra = WatchFaceSetup(
        id: "modular-ultra",
        face: "Modular Ultra",
        summary: "The seal in the middle, with the prayer on one side and the Zikr on the other.",
        ultraOnly: true,
        fileName: "DarulIrfan-ModularUltra",
        needsFile: false,
        slots: [
            Slot(place: "Top left", item: "Today's Prayers", isOurs: true),
            Slot(place: "Top middle", item: "Hijri Date", isOurs: true),
            Slot(place: "Top right", item: "Next Zikr", isOurs: true),
            Slot(place: "Middle", item: "Prayer and Zikr", isOurs: true),
            Slot(place: "Bottom left", item: "Weather", isOurs: false),
            Slot(place: "Bottom middle", item: "Silsila Seal", isOurs: true),
            Slot(place: "Bottom right", item: "Battery", isOurs: false)
        ]
    )

    /// Infograph: hands, four corners and four circles, on every watch.
    static let infograph = WatchFaceSetup(
        id: "infograph",
        face: "Infograph",
        summary: "Hands, with the seal at the top and the day's weather and activity kept.",
        ultraOnly: false,
        fileName: "DarulIrfan-Infograph",
        needsFile: false,
        slots: [
            Slot(place: "Top left corner", item: "Weather", isOurs: false),
            Slot(place: "Top right corner", item: "UV Index", isOurs: false),
            Slot(place: "Bottom left corner", item: "Battery", isOurs: false),
            Slot(place: "Bottom right corner", item: "Next Prayer", isOurs: true),
            Slot(place: "Top circle", item: "Silsila Seal", isOurs: true),
            Slot(place: "Left circle", item: "Next Zikr", isOurs: true),
            Slot(place: "Right circle", item: "Activity", isOurs: false),
            Slot(place: "Bottom circle", item: "Hijri Date", isOurs: true)
        ]
    )

    /// Photos: the seal as the whole face. It has two places only.
    static let photos = WatchFaceSetup(
        id: "photos",
        face: "Photos",
        summary: "The seal as the whole face, with the date above the time and one line below it.",
        ultraOnly: false,
        fileName: "DarulIrfan-Photos",
        needsFile: true,
        slots: [
            Slot(place: "Above the time", item: "Hijri Date", isOurs: true),
            Slot(place: "Below the time", item: "Prayer and Zikr", isOurs: true)
        ]
    )

    static let all: [WatchFaceSetup] = [modularUltra, infograph, photos]

    /// The set-ups the page lists: every one that can be made by hand, and
    /// the others once their file is in the app.
    static func listed(in bundle: Bundle = .main) -> [WatchFaceSetup] {
        all.filter { !$0.needsFile || $0.fileURL(in: bundle) != nil }
    }
}

/// The row in Settings › Widgets that opens the page.
struct WatchFaceGalleryLink: View {
    var body: some View {
        DIElevatedCard {
            HStack(spacing: DISpacing.sm) {
                ZStack {
                    Circle().fill(DIColor.accent.opacity(0.14))
                    Image(systemName: "applewatch.watchface")
                        .diInterfaceFont(.subheadline, weight: .semibold)
                        .foregroundStyle(DIColor.accent)
                }
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple Watch faces")
                        .diInterfaceFont(.headline, design: .serif)
                        .foregroundStyle(DIColor.textPrimary)
                    Text("The Darul Irfan dial, and Apple's faces set up for it")
                        .diInterfaceFont(.footnote)
                        .foregroundStyle(DIColor.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: DISpacing.xs)
                Image(systemName: "chevron.forward")
                    .diInterfaceFont(.footnote, weight: .semibold)
                    .foregroundStyle(DIColor.textMuted)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

struct WatchFaceGalleryView: View {
    @State private var failed = false
    @State private var adding: String?

    private let setups = WatchFaceSetup.listed()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.md) {
                SettingsBrandBanner(
                    titleKey: "Apple Watch",
                    subtitleKey: "The seal on your wrist"
                )
                .diAppear()

                Text("Apple makes every watch face itself, and only you can add one: no app can put a face on your watch or into the Face Gallery. Darul Irfan gives you its own dial in the Watch app, and its complications for Apple's faces.")
                    .diInterfaceFont(.subheadline)
                    .foregroundStyle(DIColor.textMuted)
                    .padding(.horizontal, DISpacing.xs)

                dialCard
                    .diAppear(delay: 0.04)

                Text("Apple's faces, set up for Darul Irfan")
                    .diInterfaceFont(.headline, design: .serif)
                    .foregroundStyle(DIColor.textPrimary)
                    .padding(.horizontal, DISpacing.xs)
                    .padding(.top, DISpacing.xs)
                    .accessibilityAddTraits(.isHeader)

                WatchGalleryStepsCard(
                    systemImage: "applewatch.watchface",
                    titleKey: "How to set up a face",
                    steps: [
                        "Open the Watch app on your iPhone and tap Face Gallery.",
                        "Choose the face named below and scroll to Complications.",
                        "For each place, choose Darul Irfan and the complication named below. Then tap Add."
                    ]
                )
                .diAppear(delay: 0.08)

                ForEach(Array(setups.enumerated()), id: \.element.id) { index, setup in
                    setupCard(setup)
                        .diAppear(delay: 0.12 + 0.04 * Double(index))
                }

                WatchGalleryStepsCard(
                    systemImage: "square.stack.3d.up.fill",
                    titleKey: "Zikr in the Smart Stack",
                    steps: [
                        "Turn the crown upwards on the watch face to open the Smart Stack.",
                        "On watchOS 26 and later, the Zikr Time card can come up there by itself around each Zikr.",
                        "Tap it to open the Zikr in Darul Irfan on the watch."
                    ]
                )

                Text("A complication cannot move: on Apple's faces the seal is still. It moves in the Darul Irfan dial, and rests when your wrist is down.")
                    .diInterfaceFont(.footnote)
                    .foregroundStyle(DIColor.textMuted)
                    .padding(.horizontal, DISpacing.xs)
            }
            .padding(DISpacing.md)
        }
        .diScreenBackground()
        .navigationTitle("Apple Watch")
        .navigationBarTitleDisplayMode(.inline)
        .alert("The face was not added", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Set it up by hand with the places listed on this page.")
        }
    }

    // MARK: The dial in the Watch app

    private var dialCard: some View {
        DIElevatedCard {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                HStack(alignment: .center, spacing: DISpacing.md) {
                    WatchDialPicture()
                        .frame(width: 112, height: 112)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: DISpacing.xs) {
                        Text("The Darul Irfan dial")
                            .diInterfaceFont(.headline, design: .serif)
                            .foregroundStyle(DIColor.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        Text("The seal fills the dial. The hands travel round it and never cross the Names at its centre.")
                            .diInterfaceFont(.footnote)
                            .foregroundStyle(DIColor.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                WatchGalleryStep(number: 1, text: "Open Darul Irfan on your Apple Watch. The day, today's prayers, the prayer and the Zikr are in the four corners.")
                WatchGalleryStep(number: 2, text: "Tap the prayer or the Zikr to open it. While Our Sheikh's Zikr is heard on your iPhone, the Zikr page shows its stages.")
                WatchGalleryStep(number: 3, text: "To keep the dial up longer, open Settings on the watch, then General and Return to Clock, and choose Darul Irfan.")
            }
        }
    }

    // MARK: One of Apple's faces

    private func setupCard(_ setup: WatchFaceSetup) -> some View {
        DIElevatedCard {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                HStack(alignment: .firstTextBaseline, spacing: DISpacing.sm) {
                    Text(verbatim: setup.face)
                        .diInterfaceFont(.headline, design: .serif)
                        .foregroundStyle(DIColor.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    if setup.ultraOnly {
                        Text(verbatim: "Apple Watch Ultra")
                            .diInterfaceFont(.caption, weight: .semibold)
                            .foregroundStyle(DIColor.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(DIColor.accent.opacity(0.14)))
                    }
                }
                Text(LocalizedStringKey(setup.summary))
                    .diInterfaceFont(.footnote)
                    .foregroundStyle(DIColor.textMuted)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(setup.slots) { slot in
                    HStack(alignment: .firstTextBaseline, spacing: DISpacing.sm) {
                        Text(LocalizedStringKey(slot.place))
                            .diInterfaceFont(.subheadline)
                            .foregroundStyle(DIColor.textMuted)
                        Spacer(minLength: DISpacing.xs)
                        if slot.isOurs {
                            Text(LocalizedStringKey(slot.item))
                                .diInterfaceFont(.subheadline, weight: .semibold)
                                .foregroundStyle(DIColor.textPrimary)
                        } else {
                            Text(verbatim: slot.item)
                                .diInterfaceFont(.subheadline)
                                .foregroundStyle(DIColor.textPrimary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }

                if let file = setup.fileURL() {
                    Button {
                        add(setup, file: file)
                    } label: {
                        Label("Add Apple Watch Face", systemImage: "applewatch.watchface")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(DIPrimaryButtonStyle())
                    .disabled(adding != nil)
                    .padding(.top, DISpacing.xs)
                }
            }
        }
    }

    /// Hands the set-up's file to the Watch app on the iPhone, which shows
    /// the face and asks the person to add it. Apple allows nothing more
    /// silent than this.
    private func add(_ setup: WatchFaceSetup, file: URL) {
        adding = setup.id
        CLKWatchFaceLibrary().addWatchFace(at: file) { error in
            let didFail = error != nil
            Task { @MainActor in
                adding = nil
                if didFail { failed = true }
            }
        }
    }
}

/// A numbered step, as the Widgets page writes them.
private struct WatchGalleryStep: View {
    let number: Int
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DISpacing.sm) {
            Text(verbatim: "\(number)")
                .diInterfaceFont(.subheadline, weight: .bold)
                .foregroundStyle(DIColor.accent)
                .frame(minWidth: 16)
            Text(text)
                .diInterfaceFont(.subheadline)
                .foregroundStyle(DIColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct WatchGalleryStepsCard: View {
    let systemImage: String
    let titleKey: LocalizedStringKey
    let steps: [LocalizedStringKey]

    var body: some View {
        DIElevatedCard {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                HStack(spacing: DISpacing.sm) {
                    ZStack {
                        Circle().fill(DIColor.accent.opacity(0.14))
                        Image(systemName: systemImage)
                            .diInterfaceFont(.subheadline, weight: .semibold)
                            .foregroundStyle(DIColor.accent)
                    }
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                    Text(titleKey)
                        .diInterfaceFont(.headline, design: .serif)
                        .foregroundStyle(DIColor.textPrimary)
                }
                .accessibilityAddTraits(.isHeader)

                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    WatchGalleryStep(number: index + 1, text: step)
                }
            }
        }
    }
}

/// A still picture of the Watch app's dial: the seal on the star, the minute
/// marks round it, the hands at ten past ten in the seal's green ring.
private struct WatchDialPicture: View {
    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(Color.black)
                Circle()
                    .stroke(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: size * 0.035, dash: [1, size * 0.036]))
                    .frame(width: size * 0.84, height: size * 0.84)
                DIOctagram(innerRatio: 0.78)
                    .fill(DIColor.primaryDeep)
                    .overlay(DIOctagram(innerRatio: 0.78).stroke(DIColor.accent.opacity(0.8), lineWidth: 1))
                    .frame(width: size * 0.74, height: size * 0.74)
                Image("BrandEmblem")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size * 0.65, height: size * 0.65)
                    .clipShape(Circle())
                Capsule()
                    .fill(Color.white)
                    .frame(width: size * 0.03, height: size * 0.075)
                    .offset(y: -size * 0.215)
                    .rotationEffect(.degrees(305))
                Capsule()
                    .fill(Color.white)
                    .frame(width: size * 0.018, height: size * 0.135)
                    .offset(y: -size * 0.245)
                    .rotationEffect(.degrees(54))
            }
            .frame(width: size, height: size)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        // A clock is never mirrored, whatever the language.
        .environment(\.layoutDirection, .leftToRight)
    }
}
