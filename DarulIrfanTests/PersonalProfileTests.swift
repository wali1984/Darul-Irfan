import Foundation
import XCTest
@testable import DarulIrfan

/// More > Name (owner, 9 December 2026: "Under More tab, Add an option to
/// select User Name with Gender"): a name and a gender kept in the settings
/// on this phone, both optional, and the name over the date on My Day's main
/// card. Settings saved before them load as they were.
final class PersonalProfileTests: XCTestCase {

    // MARK: - Kept with the settings

    /// Nothing is set until the person sets it, and the gender's saved
    /// values never change.
    func testNothingIsSetAtFirstAndTheGendersSavedValuesAreFixed() {
        XCTAssertNil(AppSettings().profile.name)
        XCTAssertNil(AppSettings().profile.gender)
        XCTAssertEqual(AppSettings.default.profile, PersonalProfile())
        XCTAssertEqual(PersonalGender.allCases, [.male, .female])
        XCTAssertEqual(PersonalGender.male.rawValue, "male")
        XCTAssertEqual(PersonalGender.female.rawValue, "female")
    }

    /// Settings saved by a build before the name and gender load with every
    /// choice they held, and no name or gender.
    func testSettingsSavedBeforeTheProfileStillLoad() throws {
        var saved = AppSettings()
        saved.language = .urdu
        saved.theme = .dark
        saved.hasCompletedOnboarding = true
        saved.hijri.dayOffset = 1
        saved.encouragement.zikrCheckIn = false
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        XCTAssertNotNil(object.removeValue(forKey: "profile"), "The name and gender are saved under their own key")
        let older = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(older.profile, PersonalProfile())
        XCTAssertEqual(older, saved, "Every other choice is read as it was saved")

        // A record from the first builds, with only a few choices in it.
        let first = try JSONDecoder().decode(
            AppSettings.self,
            from: Data(#"{"language":"ur","theme":"dark","hasCompletedOnboarding":true}"#.utf8)
        )
        XCTAssertEqual(first.language, .urdu)
        XCTAssertTrue(first.hasCompletedOnboarding)
        XCTAssertNil(first.profile.name)
        XCTAssertNil(first.profile.gender)
    }

    /// The name and gender are saved and read back as they were, through the
    /// same store the app keeps its settings in.
    func testTheProfileRoundTrips() async throws {
        let database = try await AppDatabase.inMemory()
        let store = SettingsStore(database: database)
        for profile in [
            PersonalProfile(name: "Ahmad", gender: .male),
            PersonalProfile(name: "Maryam", gender: .female),
            PersonalProfile(name: "Ahmad", gender: nil),
            PersonalProfile(name: nil, gender: .female),
            PersonalProfile(),
        ] {
            var settings = AppSettings()
            settings.hasCompletedOnboarding = true
            settings.profile = profile
            await store.save(settings)
            let loaded = await store.load()
            XCTAssertEqual(loaded.profile, profile)
            XCTAssertEqual(loaded, settings)

            let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
            XCTAssertEqual(decoded, settings)
        }

        // The gender is saved as its fixed value.
        var settings = AppSettings()
        settings.profile = PersonalProfile(name: "Maryam", gender: .female)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
        let profile = try XCTUnwrap(object["profile"] as? [String: Any])
        XCTAssertEqual(profile["gender"] as? String, "female")
        XCTAssertEqual(profile["name"] as? String, "Maryam")
    }

    /// A profile this build cannot read (a gender added later, a name of the
    /// wrong kind) is left unset; it never costs the person their other
    /// settings, which a failed read would put back to the defaults.
    func testAProfileThisBuildCannotReadCostsNothingElse() throws {
        let unknownGender = try JSONDecoder().decode(
            AppSettings.self,
            from: Data(#"{"theme":"dark","hasCompletedOnboarding":true,"profile":{"name":"Ahmad","gender":"other"}}"#.utf8)
        )
        XCTAssertEqual(unknownGender.theme, .dark)
        XCTAssertTrue(unknownGender.hasCompletedOnboarding)
        XCTAssertEqual(unknownGender.profile.name, "Ahmad")
        XCTAssertNil(unknownGender.profile.gender)

        let wrongKinds = try JSONDecoder().decode(
            AppSettings.self,
            from: Data(#"{"theme":"dark","profile":{"name":5,"gender":true}}"#.utf8)
        )
        XCTAssertEqual(wrongKinds.theme, .dark)
        XCTAssertEqual(wrongKinds.profile, PersonalProfile())

        let notAProfile = try JSONDecoder().decode(
            AppSettings.self,
            from: Data(#"{"theme":"dark","hasCompletedOnboarding":true,"profile":"Ahmad"}"#.utf8)
        )
        XCTAssertEqual(notAProfile.theme, .dark)
        XCTAssertTrue(notAProfile.hasCompletedOnboarding)
        XCTAssertEqual(notAProfile.profile, PersonalProfile())
    }

    // MARK: - The name

    /// The name is kept on one line, without spaces at either end, and at
    /// most 80 characters long; a name of spaces is no name.
    func testTheNameIsKeptTrimmedOnOneLineAndAtMost80Characters() throws {
        XCTAssertEqual(PersonalProfile.nameLimit, 80)
        XCTAssertEqual(PersonalProfile.cleanName("  Ahmad  "), "Ahmad")
        XCTAssertEqual(PersonalProfile.cleanName("Ahmad\nRaza"), "Ahmad Raza")
        XCTAssertEqual(PersonalProfile.cleanName("Ahmad Raza"), "Ahmad Raza")
        XCTAssertNil(PersonalProfile.cleanName(""))
        XCTAssertNil(PersonalProfile.cleanName("   \n  "))

        let long = String(repeating: "a", count: 100)
        XCTAssertEqual(PersonalProfile.cleanName(long), String(repeating: "a", count: 80))
        // Cut at 80, the end is trimmed again.
        let spaced = String(repeating: "a", count: 79) + " b"
        XCTAssertEqual(PersonalProfile.cleanName(spaced), String(repeating: "a", count: 79))
        // Characters as a reader counts them, not their parts: a letter with
        // a combining accent (U+0301) counts once.
        let acute = try XCTUnwrap(Unicode.Scalar(UInt32(0x0301)))
        let accented = String(repeating: "e" + String(acute), count: 90)
        XCTAssertEqual(accented.unicodeScalars.count, 180)
        XCTAssertEqual(PersonalProfile.cleanName(accented)?.count, 80)

        XCTAssertNil(PersonalProfile().shownName)
        XCTAssertNil(PersonalProfile(name: "   ").shownName)
        XCTAssertEqual(PersonalProfile(name: " Ahmad ").shownName, "Ahmad")
        XCTAssertEqual(PersonalProfile(name: "Ahmad", gender: .male).shownName, "Ahmad")
    }

    // MARK: - Where it is found

    /// Name is the row right after About Darul Irfan App, in both phases,
    /// with a glyph of its own (the signed-in account's "Your name" row has
    /// person.fill); search finds its page in Settings.
    func testNameFollowsAboutAndIsFoundBySearch() {
        XCTAssertEqual(Array(SettingsEntry.allCases.prefix(3)), [.aboutCentre, .about, .name])
        XCTAssertEqual(SettingsEntry.name.title, "Name")
        XCTAssertEqual(SettingsEntry.name.id, "name")
        XCTAssertNotEqual(SettingsEntry.name.systemImage, "person.fill")
        XCTAssertFalse(SettingsEntry.name.isGold)

        let english: (SearchAppDestination) -> [String] = { $0.nameKeys }
        for fullApp in [false, true] {
            XCTAssertTrue(SearchAppDestination.name.isAvailable(fullApp: fullApp))
            XCTAssertEqual(SearchAppDestination.matches(for: "name", fullApp: fullApp, names: english).first, .name)
            XCTAssertEqual(SearchAppDestination.name.areaKey(fullApp: fullApp), "Settings")
        }
        XCTAssertEqual(SearchAppDestination.matches(for: "99", names: english), [.names])
        XCTAssertEqual(SearchAppDestination.matches(for: "99 Names", names: english), [.names])
    }

    /// The page's words are in the catalogue in both languages. "Gender not
    /// set" reads "Not set" in English; its Urdu is not the Location row's.
    func testThePagesWordsReadInBothLanguages() throws {
        let urduPath = Bundle.main.path(forResource: "ur", ofType: "lproj")
        try XCTSkipIf(urduPath == nil, "The ur strings are not visible to this test host")
        let urdu = try XCTUnwrap(urduPath.flatMap { Bundle(path: $0) })
        let keys = [
            "Name", "Your name", "Gender", "Gender not set", "Male", "Female", "Save",
            "A name and gender you enter under More stay on this phone.",
            "A name and gender you enter under Halqah stay on this phone.",
        ]
        for key in keys {
            XCTAssertNotEqual(urdu.localizedString(forKey: key, value: nil, table: nil), key, key)
        }
        XCTAssertNotEqual(
            urdu.localizedString(forKey: "Gender not set", value: nil, table: nil),
            urdu.localizedString(forKey: "Not set", value: nil, table: nil)
        )
        // The privacy line names the fifth tab as the app does.
        let more = urdu.localizedString(forKey: "More", value: nil, table: nil)
        XCTAssertTrue(
            urdu.localizedString(forKey: "A name and gender you enter under More stay on this phone.", value: nil, table: nil)
                .contains(more)
        )
        if let englishPath = Bundle.main.path(forResource: "en", ofType: "lproj"), let english = Bundle(path: englishPath) {
            XCTAssertEqual(english.localizedString(forKey: "Gender not set", value: nil, table: nil), "Not set")
        }
    }

    // MARK: - The privacy line, by the app the person sees

    private static let underMore = "A name and gender you enter under More stay on this phone."
    private static let underHalqah = "A name and gender you enter under Halqah stay on this phone."

    /// The app's Urdu strings; without them the test is left out.
    private func urduStrings() throws -> Bundle {
        let path = Bundle.main.path(forResource: "ur", ofType: "lproj")
        try XCTSkipIf(path == nil, "The ur strings are not visible to this test host")
        return try XCTUnwrap(path.flatMap { Bundle(path: $0) })
    }

    /// Phase 1 (everyone, the switch off or never offered): the line names
    /// the fifth tab More, «مزید» in Urdu, as the tab itself is named.
    @MainActor
    func testInPhaseOneThePrivacyLineNamesMore() throws {
        for phase in [AppPhase(offered: false, chosen: false), AppPhase(offered: true, chosen: false)] {
            XCTAssertFalse(phase.showsFullApp)
            XCTAssertEqual(PersonalProfile.privacyNoteKey(fullApp: phase.showsFullApp), Self.underMore)
        }
        let urdu = try urduStrings()
        let line = urdu.localizedString(forKey: Self.underMore, value: nil, table: nil)
        XCTAssertNotEqual(line, Self.underMore)
        XCTAssertTrue(line.contains("«" + urdu.localizedString(forKey: "More", value: nil, table: nil) + "»"), line)
        XCTAssertFalse(line.contains(urdu.localizedString(forKey: "Halqah", value: nil, table: nil)), line)
        XCTAssertEqual(line.unicodeScalars.last?.value, 0x06D4)
    }

    /// The full app (offered and switched on): the fifth tab is Halqah, and
    /// the line names it so, «حلقہ» in Urdu. Switched off again, the line is
    /// Phase 1's once more.
    @MainActor
    func testInTheFullAppThePrivacyLineNamesHalqah() throws {
        let phase = AppPhase(offered: true, chosen: true)
        XCTAssertTrue(phase.showsFullApp)
        XCTAssertEqual(PersonalProfile.privacyNoteKey(fullApp: phase.showsFullApp), Self.underHalqah)
        phase.choose(false)
        XCTAssertEqual(PersonalProfile.privacyNoteKey(fullApp: phase.showsFullApp), Self.underMore)
        phase.choose(true)
        XCTAssertEqual(PersonalProfile.privacyNoteKey(fullApp: phase.showsFullApp), Self.underHalqah)

        let urdu = try urduStrings()
        let line = urdu.localizedString(forKey: Self.underHalqah, value: nil, table: nil)
        XCTAssertNotEqual(line, Self.underHalqah)
        XCTAssertTrue(line.contains("«" + urdu.localizedString(forKey: "Halqah", value: nil, table: nil) + "»"), line)
        XCTAssertFalse(line.contains(urdu.localizedString(forKey: "More", value: nil, table: nil)), line)
        XCTAssertEqual(line.unicodeScalars.last?.value, 0x06D4)
        // The rest of the sentence is Phase 1's, word for word.
        let phaseOne = urdu.localizedString(forKey: Self.underMore, value: nil, table: nil)
        XCTAssertEqual(Array(line.split(separator: " ").dropFirst()), Array(phaseOne.split(separator: " ").dropFirst()))
    }
}
