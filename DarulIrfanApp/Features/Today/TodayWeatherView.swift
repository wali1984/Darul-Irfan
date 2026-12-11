import SwiftUI

@MainActor
struct TodayWeatherView: View {
    let snapshot: CityWeatherSnapshot?
    let city: String
    let timeZone: TimeZone
    /// On Today's scene: the city and its weather in one small pill under
    /// DARUL IRFAN (the Markaz look), in the scene's inks; nil draws the row
    /// as before. Without weather the pill holds the city alone.
    var pill: TodaySceneInk? = nil
    @Environment(\.scenePhase) private var scenePhase
    @State private var unit = CityWeatherSnapshot.deviceUnit()
    @State private var showing = false
    @State private var linkFailed = false
    @Environment(\.openURL) private var openURL
    @Environment(\.locale) private var locale
    private static let legal = URL(string: "https://weatherkit.apple.com/legal-attribution.html")!

    var body: some View {
        HStack(spacing: 8) {
            if let pill {
                pillView(pill)
            } else if let snapshot {
                Button { showing = true } label: {
                    HStack(spacing: 10) {
                        Text("Local weather").diInterfaceFont(.subheadline, weight: .medium).foregroundStyle(.white.opacity(0.9))
                        Text(verbatim: "·").diInterfaceFont(.subheadline).foregroundStyle(Color(hex: 0xFFE3A0).opacity(0.65))
                        Text(verbatim: CityWeatherSnapshot.temperature(snapshot.temperatureCelsius, unit: unit, locale: locale)).diInterfaceFont(.headline, weight: .semibold).foregroundStyle(Color(hex: 0xFFE3A0))
                    }.monospacedDigit().padding(.horizontal, 14).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 44)
                        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color(hex: 0xFFE3A0).opacity(0.22), lineWidth: 1) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Local weather"))
                .accessibilityValue(Text(verbatim: CityWeatherSnapshot.temperature(snapshot.temperatureCelsius, unit: unit, locale: locale)))
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { unit = CityWeatherSnapshot.deviceUnit() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)) { _ in
            unit = CityWeatherSnapshot.deviceUnit()
        }
        .sheet(isPresented: $showing) {
            sheet
        }
    }

    /// Pin, city, the temperature and the sky (sun by day, moon at night):
    /// 24 pt tall, 12 pt text. With weather, a tap opens its sheet.
    @ViewBuilder
    private func pillView(_ ink: TodaySceneInk) -> some View {
        let label = HStack(spacing: 5) {
            Image(systemName: "mappin.and.ellipse")
                .font(.system(size: 10, weight: .semibold))
                .opacity(0.85)
                .accessibilityHidden(true)
            Text(verbatim: city)
                .diInterfaceFont(.caption, weight: .semibold, scaledSize: DIBrand.readsUrdu(locale) ? nil : 12)
                .lineLimit(1)
            if let snapshot {
                Text(verbatim: "·").opacity(0.5).accessibilityHidden(true)
                Text(verbatim: CityWeatherSnapshot.temperature(snapshot.temperatureCelsius, unit: unit, locale: locale))
                    .font(.system(size: 12, weight: .bold).monospacedDigit())
                    .foregroundStyle(ink.pillAccent)
                Image(systemName: snapshot.isDaylight ? "sun.max.fill" : "moon.stars.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ink.pillAccent)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(ink.ink)
        .padding(.leading, 7)
        .padding(.trailing, 9)
        .frame(minHeight: 24)
        .background(Capsule().fill(ink.glassFill))
        .overlay(Capsule().stroke(ink.glassEdge, lineWidth: 1))
        .fixedSize()
        if let snapshot {
            Button { showing = true } label: { label.frame(minHeight: 44).contentShape(Rectangle()) }
                .buttonStyle(DIPressableStyle())
                .accessibilityLabel(Text("Local weather"))
                .accessibilityValue(Text(verbatim: "\(city), \(CityWeatherSnapshot.temperature(snapshot.temperatureCelsius, unit: unit, locale: locale))"))
        } else {
            label
                .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var sheet: some View {
        Group {
            if let snapshot {
                NavigationStack {
                    Form {
                        Section {
                            VStack(spacing: 10) {
                                Text(verbatim: city).diInterfaceFont(.headline)
                                Text(verbatim: CityWeatherSnapshot.temperature(snapshot.temperatureCelsius, unit: unit, locale: locale))
                                    .font(.system(size: 44, weight: .light).monospacedDigit()).foregroundStyle(DIColor.primary)
                            }.frame(maxWidth: .infinity).padding(.vertical, 12)
                            LabeledContent("Feels like") { Text(verbatim: CityWeatherSnapshot.temperature(snapshot.feelsLikeCelsius, unit: unit, locale: locale)) }
                            LabeledContent("Humidity") { Text(verbatim: "\(Int((snapshot.humidity * 100).rounded()))%") }
                            LabeledContent("Updated") { Text(snapshot.observedAt, format: Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone)) }
                        }
                        LabeledContent("Temperature unit") { Text("Follows phone settings") }
                        Section {
                            Button {
                                openURL(Self.legal) { accepted in linkFailed = !accepted }
                            } label: {
                                HStack(spacing: 16) {
                                    Image("AppleWeatherMark").renderingMode(.original).resizable().scaledToFit().frame(width: 77, height: 14)
                                    Text("Apple Weather data sources").diInterfaceFont(.caption).foregroundStyle(.white)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(14).frame(minHeight: 44)
                                    .background(Color(hex: 0x086B50), in: RoundedRectangle(cornerRadius: 12))
                            }.accessibilityLabel(Text("Apple Weather data sources"))
                        } footer: {
                            Text("Apple Weather uses your selected city's approximate location. Precise device coordinates are not sent.")
                        }
                    }
                    .diInterfaceFont(.body)
                    .scrollContentBackground(.hidden)
                    .diScreenBackground()
                    .navigationTitle("Local weather")
                    .alert("Unable to open link", isPresented: $linkFailed) {
                        Button("OK", role: .cancel) { }
                    } message: {
                        Text("No app could open this link. Please check that a suitable app is installed.")
                    }
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showing = false } } }
                }
                .environment(\.timeZone, timeZone)
                .presentationDetents([.medium, .large])
            }
        }
    }
}
