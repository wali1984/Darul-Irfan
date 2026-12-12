import XCTest

/// Screenshots of the redesigned screens, for checking against the boards
/// (parity-spec/redesign/boards) before a release: every tab, the Prayer times
/// page, the readers' sections, Discover's three sections and the fifth tab,
/// in English and Urdu, light and dark.
///
/// Runs only when the test runner is given DI_SCREENSHOTS=1, as Codemagic's
/// ios-screens workflow does (TEST_RUNNER_DI_SCREENSHOTS); the ordinary UI
/// test run skips it. DI_SCREENSHOTS=books takes only Read's books, and
/// DI_SCREENSHOTS=shajra only the Shajra. DI_SCREENSHOTS=phase1 takes what
/// Phase 1 changed, and the switch to the full app. DI_SCREENSHOTS=more-discover
/// takes the fifth tab, Discover and Today in the owner's order of December
/// 2026. DI_SCREENSHOTS=posts-notices takes Updates' Articles with their
/// samples (Posts are off for now), and the Encouragement notices with one as
/// it arrives. DI_SCREENSHOTS=myday takes My Day, Self-accountability, the
/// prayer tracker's year and the Fasting record. DI_SCREENSHOTS=leader takes
/// Our Sheikh's live stage with nobody named, then with each leader the
/// platform names. DI_SCREENSHOTS=prayer-focus takes Today's prayer card at
/// set times: the prayer whose time it is, and the next with the last, Isha
/// after midnight included; then Today with My Day the first tool and the
/// Theme of the day alone below Today's Light, Updates without Posts, Personal Zikr's
/// sequence, and the next-prayer Live Activity at the phone's own time.
/// DI_SCREENSHOTS=book-format takes the book pages and articles the layout
/// pass of 10 December 2026 changed (bookFormatTour).
/// Required routes and reading endpoints assert
/// their presence; screenshots remain available on failure.
final class RedesignScreenshotTests: XCTestCase {

    /// The labels the tour taps, in each language (Localizable.xcstrings).
    private static let labels: [String: [String: String]] = [
        "en": [
            "Quran": "Quran", "Hadith": "Hadith", "Books": "Books",
            "Bayans": "Bayans", "Updates": "Updates", "Events": "Events", "Topics": "Topics",
            "Silsila": "Silsila", "Tasbih": "Tasbih", "Tasbih of the Day": "Tasbih of the Day", "Theme of the day": "Theme of the day",
            "All times and alerts": "All times and alerts", "Done": "Done",
            "Read in App": "Read in App", "Notifications": "Notifications", "Booklets": "Booklets",
            "Pages": "Pages", "Text": "Text", "Keep reading": "Keep reading",
            "Chain of Transmission": "Chain of Transmission", "Shajra": "Shajra",
            "Articles": "Articles", "Posts": "Posts", "In congregation": "In congregation",
            "7th Latifa": "7th Latifa", "1st Latifa": "1st Latifa", "Raabta": "Raabta", "Next-prayer Live Activity": "Next-prayer Live Activity",
        ],
        "ur": [
            "Quran": "قرآن", "Hadith": "حدیث", "Books": "کتابیں",
            "Bayans": "بیانات", "Updates": "تازہ خبریں", "Events": "تقریبات", "Topics": "موضوعات",
            "Silsila": "سلسلہ", "Tasbih": "تسبیح", "Tasbih of the Day": "آج کی تسبیح", "Theme of the day": "آج کا موضوع",
            "All times and alerts": "تمام اوقات اور الرٹس", "Done": "ہو گیا",
            "Read in App": "ایپ میں پڑھیں", "Notifications": "اطلاعات", "Booklets": "کتابچے",
            "Pages": "صفحات", "Text": "متن", "Keep reading": "پڑھنا جاری رکھیں",
            "Chain of Transmission": "شجرہ مبارک", "Shajra": "شجرہ",
            "Articles": "مضامین", "Posts": "پوسٹس", "In congregation": "باجماعت",
            "7th Latifa": "ساتواں لطیفہ", "1st Latifa": "پہلا لطیفہ", "Raabta": "رابطہ", "Next-prayer Live Activity": "اگلی نماز کی لائیو ایکٹیویٹی",
        ],
    ]

    private var app: XCUIApplication!
    private var language = "en"
    private var prefix = ""

    override func setUpWithError() throws {
        try XCTSkipUnless(
            ["1", "books", "shajra", "today", "audit", "silsila", "practice", "pages", "settings", "companion", "companion-fixes", "timezone", "resources", "guide-recovery", "parahs", "reader-controls", "reader-audit", "reader-performance", "reader-position", "halqah-resources", "personal-history", "appearance-controls", "notification-choices", "tasbih-preset", "teaching-resources", "reading-controls", "audio-follow", "audio-transport", "halqah-history", "halqah-duas", "dua-race", "sheikh-stage", "pdf-controls", "halqah-schedule", "picture-refresh", "directory-detail", "recording-library", "playback-choices", "phase1", "more-discover", "posts-notices", "myday", "leader", "prayer-focus", "book-format", "bayan-notes"].contains(ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] ?? ""),
            "Screenshots run only in the ios-screens workflow"
        )
        continueAfterFailure = true
    }

    /// Runs first (tests run in name order): a fresh simulator imports the
    /// bundled content on its first launch, which can take minutes, so the
    /// tours that follow find the tab bar at once.
    func test0Warmup() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "--uitesting-complete-onboarding"]
        app.launch()
        _ = app.tabBars.buttons.firstMatch.waitForExistence(timeout: 600)
        pause(5)
    }

    func testEnglishLight() { tour(language: "en", locale: "en_US", dark: false) }
    func testEnglishDark() { tour(language: "en", locale: "en_US", dark: true) }
    func testUrduLight() { tour(language: "ur", locale: "ur_PK", dark: false) }
    func testUrduDark() { tour(language: "ur", locale: "ur_PK", dark: true) }

    /// Static reading text need not accept a tap. Its complete bounds must be
    /// inside the app and above the tab bar, including on floating-tab systems.
    private func prayerFitsReadingArea(_ prayer: XCUIElement) -> Bool {
        guard prayer.exists else { return false }
        let frame = prayer.frame
        guard !frame.isEmpty, app.frame.contains(frame) else { return false }
        let tabBar = app.tabBars.firstMatch
        if tabBar.exists && frame.maxY > tabBar.frame.minY - 8 { return false }
        let navigationBar = app.navigationBars.firstMatch
        return !navigationBar.exists || frame.minY >= navigationBar.frame.maxY
    }


    /// Tap all 30 real rows and inspect each visible reader destination and Back.
    /// Expected starts are the approved IndoPak division, not the current UI labels.
    private func parahTour(checkControls: Bool = false, allDestinations: Bool = false) {
        selectTab(1)
        guard tap(button("Quran")) else { XCTFail("Quran selector missing"); return }
        let parahWord = language == "ur" ? "پارہ" : "Parah"
        let ayahWord = language == "ur" ? "آیت" : "Ayah"
        guard tap(app.buttons[parahWord].firstMatch) else {
            shot("parahs-selector-missing"); XCTFail("Parah selector missing"); return
        }
        let expected: [(String, Int)] = [
            ("Al-Faatiha", 1),
            ("Al-Baqara", 142),
            ("Al-Baqara", 253),
            ("Aal-i-Imraan", 92),
            ("An-Nisaa", 24),
            ("An-Nisaa", 148),
            ("Al-Maaida", 83),
            ("Al-An'aam", 111),
            ("Al-A'raaf", 88),
            ("Al-Anfaal", 41),
            ("At-Tawba", 94),
            ("Hud", 6),
            ("Yusuf", 53),
            ("Al-Hijr", 2),
            ("Al-Israa", 1),
            ("Al-Kahf", 75),
            ("Al-Anbiyaa", 1),
            ("Al-Muminoon", 1),
            ("Al-Furqaan", 21),
            ("An-Naml", 60),
            ("Al-Ankaboot", 45),
            ("Al-Ahzaab", 31),
            ("Yaseen", 22),
            ("Az-Zumar", 32),
            ("Fussilat", 47),
            ("Al-Ahqaf", 1),
            ("Adh-Dhaariyat", 31),
            ("Al-Mujaadila", 1),
            ("Al-Mulk", 1),
            ("An-Naba", 1)
        ]
        for (index, target) in expected.enumerated() {
            let positionProbe = ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "reader-position"
            if positionProbe && index != 1 { continue }
            let number = index + 1
            let performanceProbe = ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "reader-performance"
            if performanceProbe && ![2, 3].contains(number) { continue }
            if checkControls && !allDestinations && ![3, 18, 27, 28].contains(number) { continue }
            let rowLabel = "\(parahWord) \(number), \(target.0), \(ayahWord) \(target.1)"
            let row = app.buttons.matching(NSPredicate(format: "label == %@", rowLabel)).firstMatch
            for _ in 0..<8 {
                if row.exists && row.isHittable { break }
                app.swipeUp(); pause(0.4)
            }
            guard row.exists && row.isHittable else {
                shot("parah-\(number)-row-missing"); XCTFail("Missing row: \(rowLabel)"); return
            }
            shot("parah-\(number)-row")
            row.tap()
            if performanceProbe { readerIdleWindow(number: number, phase: "after-open") }
            let title = app.navigationBars[target.0]
            let ayah = app.staticTexts["\(ayahWord) \(target.1)"].firstMatch
            guard title.waitForExistence(timeout: 15) else {
                shot("parah-\(number)-title-failure"); XCTFail("Wrong surah for Parah \(number)"); return
            }
            if target.1 == 1 {
                // A new surah begins with its heading and listening options.
                // Enlarged text can put the first ayah below those controls.
                shot("parah-\(number)-landing")
                let scroll = app.scrollViews.firstMatch
                guard scroll.waitForExistence(timeout: 30) else {
                    XCTFail("Reader content did not become ready"); return
                }
                for _ in 0..<16 {
                    if ayah.exists && ayah.isHittable { break }
                    // Small overlapping drags cannot jump past the first badge
                    // between a tall heading and a short first ayah.
                    scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                        .press(forDuration: 0.1, thenDragTo: scroll.coordinate(
                            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
                    pause(0.4)
                }
            }
            guard title.waitForExistence(timeout: 15), ayah.waitForExistence(timeout: 15),
                  ayah.isHittable else {
                shot("parah-\(number)-destination-failure")
                XCTFail("Expected \(target.0), ayah \(target.1)"); return
            }
            shot("parah-\(number)-reader")
            if checkControls && [3, 18, 27, 28].contains(number) && !checkReaderMenus(number: number, title: title) { return }
            if performanceProbe { readerIdleWindow(number: number, phase: "after-controls") }
            if positionProbe {
                verifyManualReadingPosition()
                return
            }
            goBack()
            guard row.waitForExistence(timeout: 10), row.isHittable else {
                shot("parah-\(number)-back-failure"); XCTFail("Back lost Parah \(number)"); return
            }
        }
    }

    /// The bayan notes under an ayah: Ayat 2:253 carries Hazrat Ameer Akram
    /// Awan (RA)'s and Hazrat Ameer Abdul Qadeer Awan (MZA)'s, two each. Opens
    /// the MZA list, plays the first and shows the player where the bayan
    /// takes the ayah up (30:12 into that recording), not at its start.
    private func bayanNotesTour() {
        selectTab(1)
        // Read reopens the last reader it had open (an earlier run leaves it
        // in Al-Baqara): step back to the list first. On the list itself the
        // bar's first button is Saved, so step back only while the Quran
        // switch is not on screen.
        for _ in 0..<3 where !(button("Quran").exists && button("Quran").isHittable) {
            let back = app.navigationBars.buttons.element(boundBy: 0)
            guard back.exists, back.isHittable else { break }
            back.tap(); pause(1)
        }
        guard tap(button("Quran")) else { XCTFail("Quran selector missing"); return }
        let parahWord = language == "ur" ? "پارہ" : "Parah"
        let ayahWord = language == "ur" ? "آیت" : "Ayah"
        guard tap(app.buttons[parahWord].firstMatch) else {
            shot("bayan-notes-parahs-missing"); XCTFail("Parah selector missing"); return
        }
        let row = app.buttons.matching(NSPredicate(format: "label == %@",
            "\(parahWord) 3, Al-Baqara, \(ayahWord) 253")).firstMatch
        for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp(); pause(0.4) }
        guard tap(row) else { shot("bayan-notes-row-missing"); XCTFail("Parah 3 row missing"); return }
        let scroll = app.scrollViews.firstMatch
        guard app.staticTexts["\(ayahWord) 253"].firstMatch.waitForExistence(timeout: 20),
              scroll.waitForExistence(timeout: 20) else {
            shot("bayan-notes-reader-missing"); XCTFail("Reader did not open at 2:253"); return
        }
        shot("bayan-notes-ayah-card")
        // The notes close the card, just above the next ayah's badge: drag
        // until that badge sits in the lower part of the screen.
        let next = app.staticTexts["\(ayahWord) 254"].firstMatch
        for _ in 0..<24 {
            if next.exists && next.frame.minY > 0 && next.frame.minY < app.frame.height * 0.78 { break }
            scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo:
                    scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
            pause(0.5)
        }
        // Every ayah's notes are in the tree: one snapshot gives their places
        // at once (asking each element is about two seconds apiece), and the
        // ones just above 254's badge are 253's.
        func noteAbove(_ name: String) -> CGRect? {
            guard next.exists, let tree = try? app.snapshot() else { return nil }
            let top = next.frame.minY
            var best: CGRect?
            func walk(_ node: any XCUIElementSnapshot) {
                let f = node.frame
                if node.elementType == .button, node.label.contains(name), f.maxY <= top + 1, f.minY > max(0, top - 500),
                   best == nil || f.minY > best!.minY {
                    best = f
                }
                node.children.forEach(walk)
            }
            walk(tree)
            return best
        }
        guard let akram = noteAbove("Akram Awan (RA)"), let mza = noteAbove("Abdul Qadeer Awan (MZA)"),
              akram.minY < mza.minY else {
            shot("bayan-notes-missing"); XCTFail("The bayan notes under 2:253 did not show"); return
        }
        shot("bayan-notes-both-sheikhs")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: mza.midX, dy: mza.midY)).tap()
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "· 2:253")).firstMatch
        guard first.waitForExistence(timeout: 5) else {
            shot("bayan-notes-menu-missing"); XCTFail("The MZA bayan list did not open"); return
        }
        shot("bayan-notes-mza-list")
        first.tap()
        let playing = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Now playing"))
        guard playing.firstMatch.waitForExistence(timeout: 30) else {
            shot("bayan-notes-not-playing"); XCTFail("The bayan did not start"); return
        }
        pause(6)
        shot("bayan-notes-playing")
        playing.firstMatch.tap()
        pause(3)
        shot("bayan-notes-player-position")
    }

    /// Deliberately separate from startup profiling: prove that a manual scroll
    /// updates the real Continue reading card and that reopening lands there.
    private func verifyManualReadingPosition() {
        let scroll = app.scrollViews.firstMatch
        guard scroll.waitForExistence(timeout: 15) else {
            XCTFail("Reader scroll view missing"); return
        }
        // Long verses can fill several screens without a badge. Stop at a
        // known later badge using real short drags, rather than assuming two
        // flings expose one or querying all 286 eager cards individually.
        let first = 144, last = 144
        let laterBadge = app.staticTexts["Ayah 144"].firstMatch
        for _ in 0..<24 {
            if laterBadge.isHittable { break }
            scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
                .press(forDuration: 0.05, thenDragTo:
                    scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.48)))
            pause(0.5)
        }
        guard laterBadge.isHittable else {
            shot("reader-position-no-visible-badge")
            XCTFail("Manual scrolling did not expose Ayah 144 within 24 short drags"); return
        }
        pause(3)
        print("READER_MANUAL_VISIBLE first=\(first) last=\(last)")
        shot("reader-position-after-manual-scroll")
        goBack()
        scrollToTop()
        let resume = app.buttons.matching(NSPredicate(
            format: "label CONTAINS[c] %@ AND label CONTAINS %@", "Continue reading", "Al-Baqara"
        )).firstMatch
        guard resume.waitForExistence(timeout: 15), resume.isHittable else {
            shot("reader-position-missing-resume")
            XCTFail("The Quran list did not offer the saved Al-Baqara position"); return
        }
        let regex = try! NSRegularExpression(pattern: "Ayah ([0-9]+) of 286")
        let text = resume.label as NSString
        guard let match = regex.firstMatch(in: resume.label, range: NSRange(location: 0, length: text.length)),
              let saved = Int(text.substring(with: match.range(at: 1))) else {
            XCTFail("Continue reading did not expose its saved ayah: \(resume.label)"); return
        }
        // The preceding card can be partially visible with its badge above
        // the viewport; any earlier/later saved ayah is outside this view.
        XCTAssertGreaterThan(saved, 142)
        XCTAssertGreaterThanOrEqual(saved, first - 1)
        XCTAssertLessThanOrEqual(saved, last)
        shot("reader-position-continue-card")
        guard tap(resume) else { XCTFail("Continue reading could not open"); return }
        let restored = app.staticTexts["Ayah \(saved)"].firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 30) && restored.isHittable,
                      "Continue reading must land on its saved ayah")
        shot("reader-position-restored")
    }

    /// No accessibility queries or screenshots inside this window. Compare the app's
    /// heartbeat gaps here with its gaps while XCTest takes snapshots and opens menus.
    private func readerIdleWindow(number: Int, phase: String) {
        print("READER_IDLE_BEGIN parah=\(number) phase=\(phase) timestamp=\(Date().timeIntervalSince1970)")
        pause(20)
        print("READER_IDLE_END parah=\(number) phase=\(phase) timestamp=\(Date().timeIntervalSince1970)")
    }

    /// Exercise the real contextual menus after the title/controls layout changes.
    private func checkReaderMenus(number: Int, title: XCUIElement) -> Bool {
        let reading = language == "ur" ? "پڑھنے کی زبان" : "Reading language"
        let options = language == "ur" ? "مطالعے کے اختیارات" : "Reader options"
        let goTo = language == "ur" ? "آیت پر جائیں" : "Go to ayah"
        let cancel = language == "ur" ? "منسوخ کریں" : "Cancel"
        guard tap(app.buttons[reading].firstMatch) else {
            XCTFail("Reading-language action missing"); return false
        }
        guard app.descendants(matching: .any).matching(identifier: "English").firstMatch.waitForExistence(timeout: 5) else {
            shot("reader-language-missing"); XCTFail("Language menu did not open"); return false
        }
        shot("parah-\(number)-language-menu")
        // Tap the navigation title outside the menu; do not change the user's reading language.
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        guard tap(app.buttons[options].firstMatch), tap(app.buttons[goTo].firstMatch) else {
            shot("reader-options-missing"); XCTFail("Go-to action missing from reader options"); return false
        }
        let alert = app.alerts.firstMatch
        guard alert.waitForExistence(timeout: 5) else {
            XCTFail("Go-to alert did not open"); return false
        }
        shot("parah-\(number)-go-to-alert")
        guard tap(alert.buttons[cancel]) else { XCTFail("Go-to cancel missing"); return false }
        return title.exists
    }

    // MARK: - The tour

    private func tour(language: String, locale: String, dark: Bool) {
        self.language = language
        prefix = "\(language)-\(dark ? "dark" : "light")"
        app = XCUIApplication()
        app.launchArguments += [
            "-AppleLanguages", "(\(language))", "-AppleLocale", locale,
            "--uitesting-complete-onboarding", dark ? "--uitesting-theme-dark" : "--uitesting-theme-light",
        ]
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "posts-notices" {
            app.launchArguments += ["--uitesting-articles", "--uitesting-posts"]
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "guide-recovery" {
            app.launchArguments.append("--uitesting-method-guide-failure")
        }
        if ["reader-audit", "reader-performance", "reader-position"].contains(ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] ?? "") {
            app.launchArguments.append("--uitesting-reader-diagnostics")
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "audio-follow" {
            app.launchArguments.append("--uitesting-audio-follow-diagnostics")
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "audio-transport" {
            app.launchArguments.append("--uitesting-audio-transport")
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "picture-refresh" {
            app.launchArguments += ["--uitesting-halqah-resources", "--uitesting-picture-refresh"]
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "playback-choices" {
            app.launchArguments += ["--uitesting-halqah-resources", "--uitesting-playback-choices"]
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "recording-library" {
            app.launchArguments += ["--uitesting-halqah-resources", "--uitesting-recording-library"]
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "directory-detail" {
            app.launchArguments += ["--uitesting-halqah-resources", "--uitesting-directory-detail"]
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "halqah-schedule" {
            app.launchArguments += ["--uitesting-halqah-resources", "--uitesting-halqah-schedule-removal"]
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "halqah-resources" {
            app.launchArguments += ["--uitesting-halqah-resources", "--uitesting-halqah-post-removal"]
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "personal-history" {
            app.launchArguments.append("--uitesting-personal-history")
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "halqah-history" {
            app.launchArguments += ["--uitesting-halqah-resources", "--uitesting-halqah-history"]
        }
        if ["halqah-duas", "dua-race"].contains(ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] ?? "") {
            app.launchArguments += ["--uitesting-halqah-resources", "--uitesting-halqah-duas"]
            if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "dua-race" {
                app.launchArguments += ["--uitesting-dua-race"]
            }
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "sheikh-stage" {
            app.launchArguments += ["--uitesting-halqah-resources", "--uitesting-sheikh-stage"]
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "leader" {
            app.launchArguments += ["--uitesting-halqah-resources", "--uitesting-leader-stage"]
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "pdf-controls" {
            app.launchArguments.append("--uitesting-pdf-controls")
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "myday" {
            // A sample of a person's days, written once where the record is empty.
            app.launchArguments.append("--uitesting-my-day-sample")
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "prayer-focus" {
            // Today's prayer card at a set time (AppClock), half an hour into
            // Dhuhr where the card is. Updates lists the platform's own feed.
            app.launchArguments.append(focusClock("12:40"))
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "book-format" {
            bookFormatTour()
            return
        }
        app.launch()
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "playback-choices" {
            playbackChoicesTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "recording-library" {
            recordingLibraryTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "directory-detail" {
            directoryDetailTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "picture-refresh" {
            pictureRefreshTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "halqah-schedule" {
            halqahScheduleTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "pdf-controls" {
            pdfControlsTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "audio-transport" {
            let phase = app.staticTexts["transport-phase"]
            XCTAssertTrue(phase.waitForExistence(timeout: 180))
            expectation(for: NSPredicate(format: "label == %@ OR label == %@", "Done", "Error"), evaluatedWith: phase)
            waitForExpectations(timeout: 150)
            shot("audio-transport-isolation")
            XCTAssertEqual(phase.label, "Done")
            XCTAssertEqual(app.staticTexts["transport-local"].label, "PASS", "Local audio clock did not advance")
            XCTAssertEqual(app.staticTexts["transport-quran"].label, "PASS", "Production transport did not reach ayah 143 without reader layout")
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "sheikh-stage" {
            sheikhStageTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "leader" {
            leaderTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "dua-race" {
            halqahDuaRaceTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "halqah-duas" {
            halqahDuaRecoveryTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "halqah-history" {
            halqahHistoryTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "personal-history" {
            populatedHistoryTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "halqah-resources" {
            halqahResourcesTour()
            return
        }
        guard app.tabBars.buttons.firstMatch.waitForExistence(timeout: 180) else {
            shot("no-tab-bar")
            XCTFail("The app did not reach its navigation tabs")
            return
        }
        pause(6)
        closePopup()
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "audio-follow" {
            audioFollowTour()
            return
        }
        if ["reader-audit", "reader-performance", "reader-position"].contains(ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] ?? "") {
            parahTour(checkControls: true, allDestinations: true)
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "reader-controls" {
            parahTour(checkControls: true)
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "bayan-notes" {
            bayanNotesTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "parahs" {
            parahTour()
            return
        }
        if ["resources", "guide-recovery"].contains(ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] ?? "") {
            contextualResourcesTour()
            return
        }
        if ["companion", "companion-fixes", "timezone"].contains(ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] ?? "") {
            companionTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "notification-choices" {
            selectTab(4)
            guard seek("settings-notifications") else { XCTFail("Notifications route missing"); return }
            shot("notification-choices-top")
            scrollShots("notification-choices", count: 6)
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "posts-notices" {
            postsNoticesTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "reading-controls" {
            readingControlsTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "tasbih-preset" {
            tasbihPresetTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "teaching-resources" {
            teachingResourcesTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "appearance-controls" {
            appearanceControlsTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "settings" {
            settingsTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "pages" {
            silsilaTour()
            practiceTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "practice" {
            shot("today-typography")
            practiceTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "silsila" {
            silsilaTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "audit" {
            auditTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "more-discover" {
            moreDiscoverTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "phase1" {
            phaseOneTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "myday" {
            myDayTour()
            return
        }
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "prayer-focus" {
            prayerFocusTour()
            return
        }

        // DI_SCREENSHOTS=books: the Books section, a book page and the reader only.
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "books" {
            selectTab(1)
            pause(3)
            booksTour()
            return
        }

        // DI_SCREENSHOTS=shajra: the Shajra only.
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "shajra" {
            shajraTour()
            return
        }

        // Today, then the Prayer times page it opens.
        selectTab(0)
        shot("today")
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "today" { return }
        scrollShots("today", count: 4)
        scrollToTop()
        if tap(button("All times and alerts")) {
            pause(3)
            shot("prayer-times")
            scrollShots("prayer-times", count: 2)
            goBack()
        }

        // Read: the Quran, Hadith and Books sections, a shelf, a book page and the reader.
        selectTab(1)
        pause(3)
        shot("read-quran")
        scrollShots("read-quran", count: 1)
        // The switch sits at the top of each reader's page.
        scrollToTop()
        if tap(button("Hadith")) {
            pause(3)
            shot("read-hadith")
            scrollShots("read-hadith", count: 1)
            scrollToTop()
        }
        booksTour()

        // Zikr.
        selectTab(2)
        pause(4)
        shot("zikr")
        scrollShots("zikr", count: 3)

        // Discover: each section, from Bayans, where it opens, and back to it.
        selectTab(3)
        pause(4)
        shot("discover-bayans")
        scrollShots("discover-bayans", count: 1)
        for (section, screens) in [("Silsila", 2), ("Updates", 1)] {
            scrollToTop()
            if tap(button(section)) {
                pause(4)
                shot("discover-\(section.lowercased())")
                scrollShots("discover-\(section.lowercased())", count: screens)
            }
        }
        scrollToTop()
        _ = tap(button("Bayans"))

        // The fifth tab (More; Halqah in the full app), and its one Notifications screen.
        selectTab(4)
        pause(4)
        shot("halqah")
        scrollShots("halqah", count: 1)
        if tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label("Notifications"))).firstMatch) {
            pause(3)
            shot("notifications")
            scrollShots("notifications", count: 2)
            goBack()
        }

        // The Shajra, from the Zikr tab and from Discover's Silsila section.
        shajraTour()
    }

    /// Read › Books, a shelf, a book page, and the reader in both modes.
    private func booksTour() {
        scrollToTop()
        guard tap(button("Books")) else {
            shot("no-books-switch")
            return
        }
        pause(3)
        shot("read-books")
        scrollShots("read-books", count: 2)
        scrollToTop()
        if tap(onScreen(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label("Booklets"))))) {
            pause(3)
            shot("books-shelf")
            tapFirstCard()
            pause(4)
            shot("book-page")
            // No check for the shelf here: the book page's back button is
            // labelled Booklets too.
            scrollShots("book-page", count: 1)
            scrollToTop()
            let read = onScreen(app.buttons.matching(NSPredicate(
                format: "label BEGINSWITH %@ OR label BEGINSWITH %@", label("Read in App"), label("Keep reading")
            )))
            // The gold button, or where it sits when it is not exposed as a button.
            if !tap(read) {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).tap()
            }
            do {
                // A book opens as its text; the printed pages are the
                // switch's second choice.
                pause(5)
                shot("book-reader-text")
                if tap(button("Pages")) {
                    pause(5)
                    shot("book-reader")
                }
                goBack()
            }
            goBack()
            goBack()
        }
        // Leave Read on the Quran, as a fresh install opens it.
        scrollToTop()
        _ = tap(button("Quran"))
    }

    /// The pages the books' layout pass changed (BookFormattingPassTests), each
    /// opened where "Keep reading" leaves it: a front page set centred, a
    /// quotation over its translation (numbered ones too, the confirmed in the
    /// Qur'an face), a quotation cut where the book leaves words out, a row of stars as a section break with
    /// a poem's title over its verse, a long verse line in halves, and a
    /// translated speech's credit in Urdu and English. The app is opened anew
    /// for each, told (in the arguments' defaults) which work was read last and
    /// at which page.
    private func bookFormatTour() {
        let opening = app.launchArguments
        let pages: [(item: String, page: Int?, name: String, scrolls: Int)] = [
            ("uploads-books-naqoosh-e-haq", 3, "front-page", 2),
            ("uploads-books-tareeq-e-saluk-fi-adab-e-shayuk", 162, "pairs", 2),
            ("uploads-books-tareeq-e-saluk-fi-adab-e-shayuk", 16, "pairs-two", 2),
            // Numbered pairs: the mushaf confirms the first two quotations
            // (in the Qur'an face, their "1-" in the pair's), not the third.
            ("uploads-books-tareeq-e-saluk-fi-adab-e-shayuk", 62, "pairs-numbered", 2),
            // A quotation cut where the book leaves words out, at the page's end.
            ("asrar-2-ur", 61, "elided-dots", 4),
            ("uploads-books-rah-nawerd-e-shauk-2", 168, "breaks-verse", 2),
            ("book-ocr-dil-darwaza", 9, "verse-halves", 2),
            ("what-is-tasawwuf-ur", nil, "credit-urdu", 2),
            ("what-is-tasawwuf", nil, "credit-english", 2),
        ]
        for entry in pages {
            app.terminate()
            app.launchArguments = opening + ["-library.lastBook", entry.item]
            if let page = entry.page {
                app.launchArguments += ["-bookText.page.\(entry.item)", "\(page)", "-library.book.choice.\(entry.item)", "text"]
            }
            app.launch()
            guard app.tabBars.buttons.firstMatch.waitForExistence(timeout: 180) else {
                shot("\(entry.name)-no-tab-bar")
                continue
            }
            pause(4)
            closePopup()
            selectTab(1)
            pause(2)
            scrollToTop()
            _ = tap(button("Books"))
            pause(3)
            // The card's label opens with the seal's, so look inside it.
            let card = onScreen(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", label("Keep reading"))))
            guard tap(card) else {
                shot("\(entry.name)-no-keep-reading")
                continue
            }
            pause(4)
            if entry.page != nil {
                // The book's page: its gold button opens the text where it was left.
                let read = onScreen(app.buttons.matching(NSPredicate(
                    format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", label("Keep reading"), label("Read in App")
                )))
                if !tap(read) {
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).tap()
                }
                pause(6)
            }
            shot(entry.name)
            scrollShots(entry.name, count: entry.scrolls)
        }
    }

    /// The Shajra: the Zikr tab's button under the ayah, the chain it opens
    /// (the top through the closing prayer), the top of the same chain opened
    /// from the Method of Zikr's own link, then the Shajra row of Discover's
    /// Silsila section, which opens the same page.
    private func shajraTour() {
        selectTab(2)
        pause(4)
        scrollToTop()
        // The button sits under the Our Sheikh card, below the first screen.
        let shajraButtons = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH %@", label("Chain of Transmission")
        ))
        var shajraSwipes = 0
        while !onScreen(shajraButtons).isHittable && shajraSwipes < 4 {
            app.swipeUp()
            pause(1)
            shajraSwipes += 1
        }
        shot("zikr-shajra-button")
        if tap(onScreen(shajraButtons)) {
            // The chain takes about three seconds to arrive.
            pause(4)
            shot("shajra")
            scrollShots("shajra", count: 3)
            // Urdu wraps to more screens than English. Reach the actual end,
            // rather than treating a fixed swipe count as full-chain coverage.
            let closingPrayer = app.staticTexts["shajra.closingPrayer"]
            var endingSwipes = 0
            while !prayerFitsReadingArea(closingPrayer) && endingSwipes < 12 {
                // Keep the gesture inside the reader, away from the floating tab bar.
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.30))
                start.press(forDuration: 0.05, thenDragTo: end)
                pause(1.5)
                endingSwipes += 1
                shot("shajra-ending-\(endingSwipes)")
            }
            let geometry = XCTAttachment(string: "Prayer: \(closingPrayer.exists ? closingPrayer.frame.debugDescription : "missing"); tab bar: \(app.tabBars.firstMatch.frame); app: \(app.frame); navigation: \(app.navigationBars.firstMatch.exists ? app.navigationBars.firstMatch.frame.debugDescription : "none")")
            geometry.name = "shajra-closing-geometry"
            geometry.lifetime = .keepAlways
            add(geometry)
            XCTAssertTrue(prayerFitsReadingArea(closingPrayer), "Entire Shajra closing prayer must fit above navigation before leaving the page")
            shot("shajra-closing-prayer")
            goBack()
        } else {
            shot("no-shajra-button")
            XCTFail("The Zikr Shajra shortcut must open the chain")
        }

        // The same chain from the link at the top of the Method of Zikr guide
        // (its tile is under Your practice, further down the Zikr tab). In
        // Urdu the guide's page font brings the whole-ink renderer, and the
        // chain opened from the page is drawn under it: the Holy Prophet's
        // sign in the first node must still sit inside its star.
        if seek("zikr-method") {
            let firstSection = app.descendants(matching: .any).matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "method-guide-section-")).firstMatch
            XCTAssertTrue(firstSection.waitForExistence(timeout: 30), "The Method of Zikr guide must load")
            let guideLink = onScreen(app.buttons.matching(NSPredicate(
                format: "label BEGINSWITH %@ AND identifier != %@",
                label("Chain of Transmission"), "method-guide-shajra-footer"
            )))
            if tap(guideLink) {
                XCTAssertTrue(app.navigationBars[label("Shajra")].waitForExistence(timeout: 10))
                // The chain takes about three seconds to arrive.
                pause(4)
                shot("shajra-via-method")
                goBack()
            } else {
                shot("no-method-shajra-link")
                XCTFail("The Method of Zikr's Chain of Transmission link must open the chain")
            }
            goBack()
        }

        // The row is one of the Silsila's pages, which left the fifth tab.
        openSilsila()
        if seek("silsila-shajra") {
            pause(4)
            shot("shajra-from-silsila")
            goBack()
        }
    }

    // MARK: - More, Discover and Today (December 2026)

    /// Discover on Silsila, its first section, at the top of the page: where
    /// the Silsila's pages are since they left the fifth tab.
    private func openSilsila() {
        selectTab(3)
        pause(2)
        scrollToTop()
        _ = tap(button("Silsila"))
        pause(2)
    }

    /// The Tasbih choice of Today's Light. The Tasbih orb above it carries
    /// the same name, so the orbs are left out.
    private var tasbihChoice: XCUIElement {
        onScreen(app.buttons.matching(NSPredicate(
            format: "label == %@ AND NOT (identifier BEGINSWITH %@)", label("Tasbih"), "quick-tool-"
        )))
    }

    /// One short drag up the page, held at its end so the page stops where
    /// the finger does: a part of a screen and no flick, so nothing is
    /// carried past. A drag that would start on the row of `obstacle`
    /// (Today's Light's switch, which can keep the page from moving) starts
    /// lower down instead.
    private func nudgeUp(by fraction: CGFloat = 0.24, clearOf obstacle: XCUIElement? = nil) {
        var start: CGFloat = 0.68
        if let obstacle, obstacle.exists {
            let row = obstacle.frame.insetBy(dx: 0, dy: -12)
            let y = app.frame.height * start
            if row.minY <= y && y <= row.maxY { start = 0.80 }
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: start)).press(
            forDuration: 0.05,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: start - fraction)),
            withVelocity: .default,
            thenHoldForDuration: 0.3
        )
        pause(0.4)
    }

    /// Whether it can be seen and tapped, clear of the tab bar.
    private func isInView(_ element: XCUIElement) -> Bool {
        element.exists && element.isHittable && element.frame.maxY < app.tabBars.firstMatch.frame.minY
    }

    /// Scrolls a little at a time until the element is in view; with
    /// `raised`, on until it is in the upper third of the page or the page
    /// ends, so what follows it shows as well and what is over it stays
    /// clear of the buttons at the top. No drag starts on the row of
    /// `obstacle`.
    @discardableResult
    private func bringUp(_ element: XCUIElement, raised: Bool = false, clearOf obstacle: XCUIElement? = nil) -> Bool {
        _ = element.waitForExistence(timeout: 6)
        var steps = 0
        while !isInView(element) && steps < 30 {
            nudgeUp(clearOf: obstacle)
            steps += 1
        }
        guard isInView(element) else { return false }
        guard raised else { return true }
        var last = element.frame.minY
        for _ in 0..<14 {
            if last <= app.frame.height * 0.30 { break }
            nudgeUp(by: 0.08, clearOf: obstacle)
            let now = element.frame.minY
            if abs(now - last) < 2 { break }
            last = now
        }
        pause(1)
        return true
    }

    /// Scrolls Today to the switch of Today's Light and chooses Tasbih.
    private func chooseTasbihCard() -> Bool {
        for _ in 0..<30 {
            let choice = tasbihChoice
            if isInView(choice) {
                choice.tap()
                pause(1.5)
                return true
            }
            nudgeUp()
        }
        return false
    }

    /// Scrolls under half a screen at a time, keeping each, so nothing
    /// between two pictures is passed over.
    private func stepShots(_ name: String, count: Int) {
        for index in 1...count {
            nudgeUp(by: 0.40)
            pause(1.2)
            shot("\(name)-\(index + 1)")
        }
    }

    /// The owner's order of 2026-12-08, as the app shows it: the fifth tab
    /// without the practice and Silsila groups, About Darul Irfan App first
    /// in Settings; Discover's switch as Silsila, Bayans, Updates, opening on
    /// Bayans (owner, 10 December 2026), with Silsila from top to bottom (the
    /// centre, the Silsila's pages, the programmes); and Today with Tasbih in
    /// Today's Light, the Theme of the day alone below it, and no Topics
    /// section. Then the full app, whose Halqah tab let go of the same two
    /// groups, and whose Discover opens on Bayans too.
    private func moreDiscoverTour() {
        // The fifth tab.
        selectTab(4)
        pause(3)
        shot("more")
        let about = app.buttons["settings-about"]
        let location = app.buttons["settings-location"]
        XCTAssertTrue(about.exists, "About Darul Irfan App must be in Settings")
        if about.exists && location.exists {
            XCTAssertLessThan(about.frame.minY, location.frame.minY, "About Darul Irfan App is the first row of Settings")
        }
        for gone in ["more-self-accountability", "more-my-day", "silsila-aboutSilsila", "silsila-teachings", "silsila-about-app"] {
            XCTAssertFalse(app.buttons[gone].exists, "\(gone) left the fifth tab")
        }
        scrollShots("more", count: 1)
        scrollToTop()
        if seek("settings-about") {
            pause(2)
            shot("about-app")
            if seek("about-admin-sign-in") {
                pause(2)
                shot("about-admin-sign-in")
                goBack()
            }
            goBack()
        }

        // Discover: it opens on Bayans; Silsila, one tap away, is shown from
        // top to bottom.
        selectTab(3)
        pause(4)
        shot("discover-bayans")
        let silsila = button("Silsila")
        let bayans = button("Bayans")
        let updates = button("Updates")
        XCTAssertTrue(bayans.exists && bayans.isSelected, "Discover opens on Bayans")
        if silsila.exists && bayans.exists && updates.exists {
            // The switch starts at the leading edge: the left in English. In
            // Urdu the three stay in one run, from either edge.
            let forwards = silsila.frame.minX < bayans.frame.minX && bayans.frame.minX < updates.frame.minX
            let backwards = silsila.frame.minX > bayans.frame.minX && bayans.frame.minX > updates.frame.minX
            XCTAssertTrue(language == "ur" ? (forwards || backwards) : forwards, "The switch must read Silsila, Bayans, Updates")
        } else {
            XCTFail("Discover must offer Silsila, Bayans and Updates")
        }
        for old in ["Events", "Topics"] {
            XCTAssertFalse(app.buttons[label(old)].exists, "\(old) must have left Discover's switch")
        }
        XCTAssertTrue(tap(silsila), "Silsila must be one tap away")
        pause(4)
        shot("discover-silsila")
        let centre = app.buttons["discover-centre"]
        let firstRow = app.buttons["silsila-aboutSilsila"]
        XCTAssertTrue(centre.exists, "The centre's card must be in Silsila")
        XCTAssertTrue(firstRow.exists, "The Silsila's pages must be in Discover")
        if centre.exists && firstRow.exists {
            XCTAssertLessThan(centre.frame.minY, firstRow.frame.minY, "The centre's card comes before the Silsila's pages")
        }
        for identifier in [
            "method-of-zikr-shortcut", "silsila-sheikhAbdulQadeerAwan", "silsila-sheikhMuhammadAkramAwan",
            "silsila-shajra", "silsila-teachings",
        ] {
            XCTAssertTrue(app.buttons[identifier].exists, "Missing in Discover's Silsila section: \(identifier)")
        }
        XCTAssertFalse(app.buttons["silsila-about-app"].exists, "About Darul Irfan App is a row of Settings")
        stepShots("discover-silsila", count: 2)

        scrollToTop()
        if seek("silsila-aboutSilsila") {
            pause(3)
            shot("silsila-about-the-silsila")
            goBack()
        }
        if seek("silsila-teachings") {
            pause(2)
            shot("silsila-teachings")
            XCTAssertTrue(app.buttons["silsila-tasawwuf"].exists, "Teachings must list its pages")
            goBack()
        }

        for section in ["Bayans", "Updates"] {
            scrollToTop()
            if tap(button(section)) {
                pause(4)
                shot("discover-\(section.lowercased())")
                scrollShots("discover-\(section.lowercased())", count: 1)
            } else {
                XCTFail("Discover must offer \(section)")
            }
        }
        scrollToTop()
        XCTAssertTrue(tap(button("Silsila")), "Silsila must stay one tap away")
        pause(2)

        // Today: the Theme of the day alone below Today's Light, then Tasbih
        // in Today's Light.
        selectTab(0)
        pause(2)
        scrollToTop()
        todayTop()
        scrollToTop()
        if chooseTasbihCard() {
            XCTAssertTrue(tasbihChoice.isSelected, "Tasbih must be the chosen card")
            bringUp(tasbihChoice, raised: true)
            XCTAssertTrue(app.buttons["today-zikr-count"].exists, "Tasbih must show the day's tasbih")
            let heading = app.descendants(matching: .any).matching(
                NSPredicate(format: "label ==[c] %@", label("Tasbih of the Day"))).firstMatch
            XCTAssertTrue(heading.exists, "The card's heading must read Tasbih of the Day")
            shot("today-light-tasbih")
        } else {
            shot("today-light-no-tasbih")
            XCTFail("Today's Light must offer Tasbih")
        }
        XCTAssertFalse(
            app.descendants(matching: .any).matching(identifier: "today-topics").firstMatch.exists,
            "The Topics section left Today"
        )

        // The full app, started again: its Halqah tab let go of the same two
        // groups, its Discover opens on Bayans, and its Silsila shows the
        // Silsila's pages too.
        app.terminate()
        app.launchArguments.append("--uitesting-full-app")
        app.launch()
        guard app.tabBars.buttons.firstMatch.waitForExistence(timeout: 180) else {
            shot("no-tab-bar-full-app")
            XCTFail("The full app did not reach its navigation tabs")
            return
        }
        pause(6)
        closePopup()
        selectTab(4)
        pause(3)
        shot("full-app-halqah")
        XCTAssertTrue(app.buttons["settings-about"].exists, "The full app's Settings opens with About Darul Irfan App too")
        XCTAssertFalse(app.buttons["silsila-teachings"].exists, "The Silsila's pages left the Halqah tab as well")
        scrollShots("full-app-halqah", count: 1)
        selectTab(3)
        pause(4)
        shot("full-app-discover-bayans")
        XCTAssertTrue(button("Bayans").isSelected, "The full app's Discover opens on Bayans too")
        XCTAssertTrue(tap(button("Silsila")), "Silsila must be one tap away")
        pause(3)
        shot("full-app-discover-silsila")
        XCTAssertTrue(app.buttons["silsila-teachings"].exists, "The full app shows the Silsila's pages in Discover too")
    }

    // MARK: - Today's prayer card

    /// The clock for the prayer-focus tour: `time` on Rawalpindi's clock (the
    /// test place) on a day in January 2027 of this run's own, so that one
    /// run's marks never meet another's. Later than the phone's own clock, as
    /// the card's countdowns need: they count against it.
    private func focusClock(_ time: String) -> String {
        let day = ["en-light": 12, "en-dark": 14, "ur-light": 16, "ur-dark": 18][prefix] ?? 20
        return String(format: "--uitesting-clock=2027-01-%02dT%@:00+05:00", day, time)
    }

    /// DI_SCREENSHOTS=prayer-focus: Today's prayer card by the owner's rule
    /// of 8 December 2026. At 12:40 Dhuhr, not marked, is Now, with the time
    /// left in its window and "I prayed"; pressed, the card moves on to Asr
    /// with Dhuhr beside it, prayed. At 16:50, past Asr's half point, Maghrib
    /// is next with Asr beside it, not marked, whose marks a tap offers. At
    /// 11:15, between sunrise and Dhuhr, Dhuhr is next with Fajr; under the
    /// card Today holds the tools, My Day first, then Today's Light and the
    /// Theme of the day alone below it, and no Personal Zikr or Topics
    /// section. At 00:05 Isha is still Now; at
    /// 01:30 Fajr is next with Isha beside it. Then the rest of the owner's
    /// list of that day: Updates without Posts, Personal Zikr's sequence, and
    /// the next-prayer Live Activity at the phone's own time. Each mark the
    /// tour makes is taken back on the prayer's chip.
    private func prayerFocusTour() {
        selectTab(0)
        closePopup()
        guard app.descendants(matching: .any)["today.prayer-focus.now"].waitForExistence(timeout: 30) else {
            shot("focus-now-missing")
            XCTFail("At 12:40 Dhuhr, not marked, must be the prayer whose time it is")
            return
        }
        pause(1)
        shot("focus-now")
        if tap(app.buttons["today.prayer-focus.prayed"]) {
            pause(2.5)
            shot("focus-after-prayed")
            XCTAssertTrue(
                app.descendants(matching: .any)["today.prayer-focus.next"].waitForExistence(timeout: 6),
                "I prayed moves the card on to the next prayer"
            )
            XCTAssertTrue(app.descendants(matching: .any)["today.prayer-focus.last"].exists, "with the last prayer beside it")
            // Prayed, in congregation, qaza, not marked: as it was.
            cycleChip("dhuhr", times: 3)
        } else {
            shot("focus-no-prayed")
            XCTFail("The prayer whose time it is must offer I prayed")
        }

        relaunchFocus(at: "16:50")
        guard app.descendants(matching: .any)["today.prayer-focus.next"].waitForExistence(timeout: 30) else {
            shot("focus-next-missing")
            XCTFail("Past Asr's half point the card must show the next prayer")
            return
        }
        pause(1)
        shot("focus-next")
        if tap(app.buttons["today.prayer-focus.last"]) {
            pause(1.5)
            shot("focus-mark-chooser")
            if tap(button("In congregation")) {
                pause(2.5)
                shot("focus-last-marked")
                // In congregation, qaza, not marked: as it was.
                cycleChip("asr", times: 2)
            } else {
                shot("focus-no-marks")
                XCTFail("The last prayer's marks must be offered")
            }
        } else {
            shot("focus-no-last")
            XCTFail("The last prayer, not marked, must offer its marks")
        }

        relaunchFocus(at: "11:15")
        XCTAssertTrue(
            app.descendants(matching: .any)["today.prayer-focus.next"].waitForExistence(timeout: 30),
            "Between sunrise and Dhuhr the card must show Dhuhr"
        )
        pause(1)
        shot("focus-after-sunrise")

        // Under the card: the tools, Today's Light, then the Theme of the
        // day just below it; no Personal Zikr (it is on the Zikr tab) and
        // no Topics section below.
        XCTAssertFalse(app.buttons["personal-zikr-entry"].exists, "Personal Zikr is no longer on Today")
        todayTop()
        // Today now ends with the Theme of the day and where reading left
        // off (Topics has left it): one more screen shows the rest of the
        // page.
        scrollShots("today-below", count: 1)
        XCTAssertFalse(app.buttons["personal-zikr-entry"].exists, "Personal Zikr is no longer on Today")
        XCTAssertFalse(
            app.descendants(matching: .any).matching(identifier: "today-topics").firstMatch.exists,
            "The Topics section left Today"
        )

        // Isha's window runs on past midnight to Fajr: five minutes past
        // midnight less than half of it has gone; at half past one more has.
        relaunchFocus(at: "00:05")
        XCTAssertTrue(
            app.descendants(matching: .any)["today.prayer-focus.now"].waitForExistence(timeout: 30),
            "Five minutes past midnight Isha must still be the prayer whose time it is"
        )
        pause(1)
        shot("focus-isha-after-midnight")
        relaunchFocus(at: "01:30")
        XCTAssertTrue(
            app.descendants(matching: .any)["today.prayer-focus.next"].waitForExistence(timeout: 30),
            "Past Isha's half point the card must show Fajr"
        )
        XCTAssertTrue(app.descendants(matching: .any)["today.prayer-focus.last"].exists, "with Isha beside it")
        pause(1)
        shot("focus-fajr-next-after-midnight")

        updatesWithoutPosts()
        personalZikrSequence()
        liveActivityAtThePhonesTime()
    }

    /// Today under the prayer card: the tools, My Day first, then Today's
    /// Light and the Theme of the day alone, just below it and in its look
    /// (owner's list of 9 December 2026, item 7; below Today's Light since
    /// 10 December).
    private func todayTop() {
        let theme = app.buttons["today-theme-of-the-day"]
        // Down past Today's Light to the card, then a short step at a time
        // until it is in the upper third: what follows it shows under it and
        // it stays clear of the buttons at the top. No drag starts on Today's
        // Light's switch on the way.
        bringUp(theme, raised: true, clearOf: tasbihChoice)
        // A step can still run on and carry the card up under the buttons:
        // back down a little at a time, from the middle of the page.
        var back = 0
        while theme.exists && theme.frame.minY < app.frame.height * 0.16 && back < 8 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).press(
                forDuration: 0.05,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.51)),
                withVelocity: .default,
                thenHoldForDuration: 0.3
            )
            pause(0.6)
            back += 1
        }
        guard isInView(theme) else {
            shot("today-no-theme")
            XCTFail("Today must show the theme of the day below Today's Light")
            return
        }
        pause(1)
        shot("today-top")
        XCTAssertTrue(
            theme.label.localizedCaseInsensitiveContains(label("Theme of the day")),
            "The card below Today's Light is the theme of the day"
        )
        let myDay = app.buttons["quick-tool-checklist"]
        let duas = app.buttons["quick-tool-hands.and.sparkles"]
        XCTAssertTrue(myDay.exists && duas.exists, "Today must offer its tools")
        XCTAssertLessThan(myDay.frame.minY, theme.frame.minY, "The theme of the day follows the tools")
        let light = tasbihChoice
        XCTAssertTrue(light.exists, "Today's Light must offer Tasbih")
        if light.exists {
            XCTAssertLessThan(light.frame.minY, theme.frame.minY, "The theme of the day follows Today's Light")
        }
        // My Day first: on the left in English, on the right in Urdu.
        if language == "ur" {
            XCTAssertGreaterThan(myDay.frame.minX, duas.frame.minX, "My Day is the first tool")
        } else {
            XCTAssertLessThan(myDay.frame.minX, duas.frame.minX, "My Day is the first tool")
        }
    }

    /// Updates while posts are off (`UpdatesFilter.showsPosts`): the
    /// platform's own feed, listed without the Sheikh's posts (Facebook and
    /// X), and no Posts filter.
    private func updatesWithoutPosts() {
        selectTab(3)
        pause(3)
        guard tap(button("Updates")) else {
            shot("no-updates")
            XCTFail("Discover must offer Updates")
            return
        }
        let listed = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "updates-item-"))
        XCTAssertTrue(listed.firstMatch.waitForExistence(timeout: 20), "Updates must list the feed")
        pause(2)
        shot("updates-no-posts")
        XCTAssertFalse(button("Posts").exists, "Posts are off: Updates must not offer them")
        let posts = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ OR identifier BEGINSWITH %@",
            "updates-item-facebook:", "updates-item-x:"
        ))
        XCTAssertEqual(posts.count, 0, "Posts are off: no post is listed")
    }

    /// Personal Zikr on the Zikr tab: its sequence, with the 1st Latifa again
    /// after the 7th Latifa and before Raabta.
    private func personalZikrSequence() {
        selectTab(2)
        pause(2)
        scrollToTop()
        guard seek("personal-zikr-entry") else { return }
        let seventh = app.switches[label("7th Latifa")].firstMatch
        guard bringUp(seventh, raised: true) else {
            shot("personal-zikr-no-stages")
            XCTFail("Personal Zikr must list its stages")
            return
        }
        // Held where the 7th Latifa, the step after it and Raabta are all in
        // sight, clear of the title at the top.
        for _ in 0..<12 {
            let top = seventh.frame.minY / app.frame.height
            if top < 0.18 {
                nudgeUp(by: -0.07)
            } else if top > 0.4 {
                nudgeUp(by: 0.07)
            } else {
                break
            }
        }
        pause(1)
        shot("personal-zikr-sequence")
        // A switch can be offered twice, as its row and as the switch itself:
        // a name straight after the same name is the same stage.
        let switches = app.switches.allElementsBoundByIndex
        let names = switches.map(\.label)
        let starts = names.indices.filter { $0 == 0 || names[$0 - 1] != names[$0] }
        let stages = starts.map { names[$0] }
        if let at = stages.firstIndex(of: label("7th Latifa")), at + 2 < stages.count {
            XCTAssertEqual(stages[at + 1], label("1st Latifa"), "The 1st Latifa again after the 7th")
            XCTAssertEqual(stages[at + 2], label("Raabta"), "and Raabta after it")
            XCTAssertEqual(switches[starts[at + 1]].value as? String, "1", "The step after the 7th is in the sequence: on")
        } else {
            XCTFail("The 7th Latifa must be followed by the 1st Latifa and Raabta: \(stages)")
        }
        goBack()
    }

    /// At the phone's own time (no set clock: a Live Activity's countdown
    /// counts against the phone's clock): the card, then the next-prayer Live
    /// Activity, switched on in Settings > Privacy, on the Dynamic Island,
    /// held open, and in the notification centre, which shows it as the Lock
    /// Screen does. Switched off again: the simulator is shared.
    private func liveActivityAtThePhonesTime() {
        app.terminate()
        app.launchArguments.removeAll { $0.hasPrefix("--uitesting-clock=") }
        app.launch()
        selectTab(0)
        closePopup()
        pause(2)
        shot("focus-phone-time")
        guard setLiveActivity(on: true) else { return }
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCUIDevice.shared.press(.home)
        pause(3)
        screenShot("live-activity-island")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)).press(forDuration: 1.2)
        pause(2)
        screenShot("live-activity-island-open")
        XCUIDevice.shared.press(.home)
        pause(1.5)
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.003)).press(
            forDuration: 0.1,
            thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.75))
        )
        pause(2.5)
        screenShot("live-activity-lock-screen")
        XCUIDevice.shared.press(.home)
        pause(1.5)
        app.activate()
        pause(2)
        setLiveActivity(on: false)
    }

    /// Sets Settings > Privacy's next-prayer Live Activity switch; false when
    /// it could not be found or set.
    @discardableResult
    private func setLiveActivity(on: Bool) -> Bool {
        selectTab(4)
        pause(2)
        let toggle = app.switches[label("Next-prayer Live Activity")].firstMatch
        if !(toggle.exists && toggle.isHittable) {
            scrollToTop()
            guard seek("settings-privacy") else { return false }
        }
        guard toggle.waitForExistence(timeout: 8) else {
            shot("no-live-activity-switch")
            XCTFail("Privacy must hold the next-prayer Live Activity switch")
            return false
        }
        let value = on ? "1" : "0"
        if toggle.value as? String != value {
            // The switch itself is at the row's trailing edge.
            toggle.coordinate(withNormalizedOffset: CGVector(dx: language == "ur" ? 0.08 : 0.92, dy: 0.5)).tap()
            pause(2)
        }
        XCTAssertEqual(toggle.value as? String, value, "The Live Activity switch must turn \(on ? "on" : "off")")
        if on { shot("live-activity-switch") }
        return toggle.value as? String == value
    }

    /// Opens the app again with the card's clock at `time`.
    private func relaunchFocus(at time: String) {
        app.terminate()
        app.launchArguments.removeAll { $0.hasPrefix("--uitesting-clock=") }
        app.launchArguments.append(focusClock(time))
        app.launch()
        selectTab(0)
        closePopup()
    }

    /// Taps a prayer's chip on Today's card `times` times: each tap moves its
    /// mark on.
    private func cycleChip(_ prayer: String, times: Int) {
        let chip = app.buttons["today.chip.\(prayer)"]
        if !(chip.waitForExistence(timeout: 4) && chip.isHittable) {
            app.swipeUp()
            pause(1)
        }
        for _ in 0..<times where chip.exists && chip.isHittable {
            chip.tap()
            pause(1.2)
        }
        scrollToTop()
    }

    // MARK: - Steps

    private var shotNumber = 0

    /// Keeps what is on screen, named so the files sort in tour order.
    private func shot(_ name: String) {
        shotNumber += 1
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = String(format: "%@-%03ld-%@", prefix, shotNumber, name)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Scrolls down a screen at a time, keeping each.
    private func scrollShots(_ name: String, count: Int) {
        for index in 1...count {
            app.swipeUp()
            pause(1.5)
            shot("\(name)-\(index + 1)")
        }
    }

    /// Updates > Articles with their samples (and no Posts: they are off for
    /// now), then the Encouragement notices: their switches in Settings, and
    /// one as it arrives, closed and opened on its buttons.
    private func postsNoticesTour() {
        selectTab(3)
        pause(4)
        guard tap(button("Updates")) else {
            shot("no-updates")
            XCTFail("Discover must offer Updates")
            return
        }
        pause(4)
        shot("updates-all")

        // Articles: the Markaz's list, and one article on its page.
        if tap(button("Articles")) {
            pause(2)
            shot("updates-articles")
            let first = app.buttons["updates-article-ar-00000000000000a1"]
            XCTAssertTrue(first.waitForExistence(timeout: 6), "The sample articles must be listed under Articles")
            XCTAssertTrue(app.buttons["updates-article-ar-00000000000000a2"].exists, "Both sample articles must be listed")
            if tap(first) {
                pause(3)
                shot("article")
                stepShots("article", count: 2)
                goBack()
            }
        } else {
            shot("no-articles")
            XCTFail("Updates must offer Articles")
        }

        // Posts are off for now (`UpdatesFilter.showsPosts`): Updates
        // offers no Posts filter, so the sample posts are listed nowhere.
        scrollToTop()
        XCTAssertFalse(button("Posts").exists, "Posts are off: Updates must not offer them")
        XCTAssertFalse(app.buttons["updates-item-facebook:sample-1"].exists, "Posts are off: no post is listed")

        // The notices: Settings > Notifications > Encouragement.
        selectTab(4)
        pause(2)
        scrollToTop()
        guard seek("settings-notifications") else { return }
        pause(2)
        allowNotifications()
        let prayer = app.switches["encouragement-prayer"]
        guard bringUp(prayer, raised: true) else {
            shot("no-encouragement")
            XCTFail("Notifications must hold the Encouragement switches")
            return
        }
        for identifier in ["encouragement-prayer", "encouragement-zikr", "encouragement-praise"] {
            XCTAssertTrue(app.switches[identifier].exists, "Missing in Encouragement: \(identifier)")
        }
        shot("encouragement")

        // One as it arrives: about five seconds after the button.
        let send = app.buttons["encouragement-send-now"]
        guard bringUp(send), send.isEnabled else {
            shot("encouragement-not-allowed")
            XCTFail("A sample notice needs notifications to be allowed")
            return
        }
        send.tap()
        pause(1)
        shot("encouragement-sent")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let banner = springboard.otherElements["NotificationShortLookView"].firstMatch
        let found = banner.waitForExistence(timeout: 7.5)
        pause(0.6)
        screenShot("notice")
        if found {
            // Held, it opens on its buttons.
            banner.press(forDuration: 1.2)
            pause(2)
            screenShot("notice-buttons")
            springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.96)).tap()
            pause(1.5)
        }
    }

    /// Gives the app leave to send notices as a person does: its own button,
    /// then the phone's question. Nothing to do once leave is given.
    private func allowNotifications() {
        let allow = app.buttons["notifications-allow"]
        guard allow.waitForExistence(timeout: 3), allow.isHittable else { return }
        allow.tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let answer = springboard.alerts.buttons.element(boundBy: 1)
        if answer.waitForExistence(timeout: 8) { answer.tap() }
        pause(2.5)
    }

    /// Keeps the whole screen, with what the phone itself shows over the
    /// app (a notice arriving), named as `shot` names.
    private func screenShot(_ name: String) {
        shotNumber += 1
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = String(format: "%@-%03ld-%@", prefix, shotNumber, name)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func companionTour() {
        let mode = ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] ?? ""
        let focused = mode != "companion"
        selectTab(0)
        guard seek("quick-tool-square.grid.2x2") else { return }
        shot("tools")
        for symbol in ["location.north.line", "calendar", "moon.haze", "star.circle", "hand.tap", "hands.and.sparkles", "sparkles", "square.grid.2x2", "checklist", "timer", "note.text"] {
            if mode == "timezone" && !["location.north.line", "calendar", "moon.haze", "hand.tap", "checklist", "note.text"].contains(symbol) { continue }
            scrollToTop()
            if seek("tool-" + symbol) {
                pause(2)
                if symbol == "calendar" {
                    let firstDay = app.staticTexts["timetable-first-day"]
                    XCTAssertTrue(firstDay.waitForExistence(timeout: 5))
                    XCTAssertTrue(firstDay.label.contains("01"), "Month must start on day 01 in the selected city's timezone")
                    assertRawalpindiMorning("timetable-first-fajr")
                }
                if symbol == "moon.haze" { assertRawalpindiMorning("fasting-suhoor") }
                shot("tool-" + symbol)
                if !focused || symbol == "timer" { scrollShots("tool-" + symbol, count: 2) }
                goBack()
            }
        }
        goBack()
        if focused { return }
        selectTab(4)
        for entry in ["appearance", "notifications", "hijriCalendar"] {
            scrollToTop()
            if seek("settings-" + entry) {
                shot("contrast-" + entry)
                goBack()
            }
        }
    }

    /// Rawalpindi Fajr is in the morning all year; UTC rendering moves it
    /// to the previous evening/midnight. Assert the rendered SwiftUI label,
    /// because testing Date.FormatStyle alone misses its environment override.
    private func assertRawalpindiMorning(_ identifier: String) {
        let value = app.staticTexts[identifier]
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        let hourText = value.label.split(separator: ":").first.map(String.init) ?? ""
        // Urdu date formatting may prefix the Western clock with an LRM.
        let hour = Int(hourText.filter { $0.isASCII && $0.isNumber }) ?? -1
        XCTAssertTrue((3...6).contains(hour), "Selected-city Fajr must be morning, got \(value.label)")
    }

    private func tasbihPresetTour() {
        selectTab(0)
        // The card is named Tasbih in Today's Light since December 2026.
        guard chooseTasbihCard() else { XCTFail("Today's Light has no Tasbih choice"); return }
        let badge = app.buttons["today-zikr-count"]
        bringUp(badge)
        let arabic = app.staticTexts["today-zikr-arabic"]
        XCTAssertTrue(arabic.exists)
        XCTAssertTrue(badge.isHittable)
        XCTAssertLessThanOrEqual(arabic.frame.maxY, badge.frame.minY, "Count must sit below Arabic, without overlap")
        shot("tasbih-preset-today")
        guard tap(badge) else { XCTFail("Count badge missing"); return }
        let counter = app.buttons["tasbih-count"]
        XCTAssertTrue(counter.waitForExistence(timeout: 20), "Badge must open a counter without an editor or list")
        guard let initial = Int(counter.value as? String ?? "") else { XCTFail("Missing count value"); return }
        for _ in 0..<3 { counter.tap() }
        XCTAssertEqual(counter.value as? String, String(initial + 3))
        shot("tasbih-preset-counted")
        let method = app.buttons["method-of-zikr-shortcut"]
        XCTAssertTrue(method.isHittable, "Guide must be available beside the counter controls")
        guard tap(method) else { XCTFail("Counter guide missing"); return }
        XCTAssertTrue(app.staticTexts["method-guide-load-error"].exists == false)
        let guideSection = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "method-guide-section-")).firstMatch
        XCTAssertTrue(guideSection.waitForExistence(timeout: 30), "Counter guide must load")
        shot("tasbih-preset-method-guide")
        goBack()
        XCTAssertTrue(counter.waitForExistence(timeout: 10))
        XCTAssertEqual(counter.value as? String, String(initial + 3), "Opening the guide must preserve the count")
        goBack()
        let footer = app.buttons["today-zikr-counter-link"]
        for _ in 0..<10 {
            if footer.exists && footer.isHittable { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.50)))
        }
        let meaning = app.staticTexts["today-zikr-meaning"]
        XCTAssertTrue(meaning.exists)
        XCTAssertLessThanOrEqual(footer.frame.minY - meaning.frame.maxY, 80,
                                 "Hidden daily cards must not stretch the Zikr footer away from its meaning")
        shot("tasbih-preset-compact-footer")
        guard tap(footer) else { XCTFail("Counter footer missing"); return }
        XCTAssertTrue(counter.waitForExistence(timeout: 20))
        XCTAssertEqual(counter.value as? String, String(initial + 3), "Footer must reuse the same progress")
        shot("tasbih-preset-reopened")
        selectTab(2)
        guard seek("zikr-tasbih") else { XCTFail("Recent counter tile missing"); return }
        XCTAssertTrue(counter.waitForExistence(timeout: 20))
        counter.tap()
        XCTAssertEqual(counter.value as? String, String(initial + 4))
        selectTab(0)
        XCTAssertTrue(counter.waitForExistence(timeout: 20))
        let refreshed = NSPredicate(format: "value == %@", String(initial + 4))
        expectation(for: refreshed, evaluatedWith: counter)
        waitForExpectations(timeout: 10)
        counter.tap()
        XCTAssertEqual(counter.value as? String, String(initial + 5), "Returning tab must preserve the other tab's increment")
        shot("tasbih-preset-cross-tab")
        goBack()
    }

    private func appearanceControlsTour() {
        selectTab(4)
        guard seek("settings-appearance") else { XCTFail("Appearance route missing"); return }
        let choices = language == "ur" ? ["روشن", "تاریک", "سسٹم", "خودکار"] : ["Light", "Dark", "System", "Auto"]
        for (index, label) in choices.enumerated() {
            let option = app.buttons[label].firstMatch
            guard tap(option) else { XCTFail("Theme choice missing: \(label)"); return }
            let selected = NSPredicate(format: "selected == true")
            expectation(for: selected, evaluatedWith: option)
            waitForExpectations(timeout: 10)
            XCTAssertTrue(option.isHittable)
            shot("appearance-choice-\(index)")
        }
        // The final Auto choice must persist without the test's initial forced theme.
        app.terminate()
        app.launchArguments.removeAll { $0 == "--uitesting-theme-dark" || $0 == "--uitesting-theme-light" }
        app.launch()
        XCTAssertTrue(app.tabBars.buttons.firstMatch.waitForExistence(timeout: 180))
        closePopup()
        selectTab(4)
        guard seek("settings-appearance") else { XCTFail("Appearance route missing after relaunch"); return }
        let automatic = app.buttons[choices[3]].firstMatch
        XCTAssertTrue(automatic.isSelected, "Auto choice must survive relaunch")
        shot("appearance-auto-relaunch")
    }

    /// Exercise the actual file viewer with a local PDF and a damaged file.
    private func pdfControlsTour() {
        let valid = app.buttons["pdf-audit-valid"].firstMatch
        guard valid.waitForExistence(timeout: 180), tap(valid) else {
            XCTFail("Local PDF fixture did not open"); return
        }
        let enlarge = app.buttons[language == "ur" ? "بڑا کریں" : "Zoom in"].firstMatch
        let reduce = app.buttons[language == "ur" ? "چھوٹا کریں" : "Zoom out"].firstMatch
        let fit = app.buttons[language == "ur" ? "صفحہ اسکرین کے مطابق کریں" : "Fit page"].firstMatch
        let share = app.buttons[language == "ur" ? "فائل شیئر کریں" : "Share file"].firstMatch
        guard enlarge.waitForExistence(timeout: 30) else {
            shot("pdf-missing-controls"); XCTFail("PDF did not expose localized zoom controls"); return
        }
        for control in [enlarge, reduce, fit, share] {
            XCTAssertTrue(control.isHittable)
            XCTAssertTrue(app.frame.contains(control.frame))
            XCTAssertGreaterThanOrEqual(control.frame.height, 44, "Undersized control: \(control.label)")
        }
        shot("pdf-fitted")
        XCTAssertTrue(tap(enlarge)); pause(1)
        shot("pdf-enlarged-once")
        XCTAssertTrue(tap(enlarge)); pause(1)
        shot("pdf-enlarged-twice")
        XCTAssertTrue(tap(reduce)); pause(1)
        shot("pdf-reduced")
        XCTAssertTrue(tap(fit)); pause(1)
        shot("pdf-reset-to-fit")
        app.swipeUp(); pause(1)
        shot("pdf-scrolled")
        XCTAssertTrue(tap(share))
        // The popover can leave underlying PDF controls hittable. Observe an
        // actual share action instead; this system label is English in both
        // language configurations of the hosted simulator.
        let saveToFiles = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Save to Files")).firstMatch
        let presented = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND hittable == true"), object: saveToFiles
        )
        guard XCTWaiter.wait(for: [presented], timeout: 10) == .completed else {
            shot("pdf-share-present-failure")
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            XCTFail("Share did not present a modal sheet"); return
        }
        pause(1)
        shot("pdf-share-sheet")
        // The current system presents sharing as a popover, not a draggable
        // bottom sheet. Tap the uncovered PDF below it to dismiss.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()
        let dismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: saveToFiles
        )
        guard XCTWaiter.wait(for: [dismissed], timeout: 10) == .completed else {
            shot("pdf-share-dismiss-failure")
            XCTFail("Share sheet did not dismiss"); return
        }
        XCTAssertTrue(enlarge.isHittable, "PDF controls must be usable after sharing closes")
        goBack()
        XCTAssertTrue(valid.waitForExistence(timeout: 10))
        XCTAssertTrue(tap(app.buttons["pdf-audit-damaged"].firstMatch))
        let error = app.staticTexts[language == "ur" ? "یہ فائل نہیں کھل سکی" : "Unable to open this file"].firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 15))
        XCTAssertFalse(enlarge.exists)
        XCTAssertFalse(share.exists)
        shot("pdf-damaged-no-controls")
        goBack()
        XCTAssertTrue(valid.waitForExistence(timeout: 10))
    }

    private func readingControlsTour() {
        // A hittable midpoint does not prove text clears the floating tab bar.
        func revealFully(_ element: XCUIElement) -> Bool {
            let surface = app.scrollViews.firstMatch.exists ? app.scrollViews.firstMatch : app.collectionViews.firstMatch
            guard surface.exists else { return false }
            for _ in 0..<20 {
                if prayerFitsReadingArea(element) { return true }
                let above = element.exists && element.frame.minY < app.navigationBars.firstMatch.frame.maxY
                surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: above ? 0.4 : 0.65))
                    .press(forDuration: 0.05, thenDragTo:
                        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: above ? 0.65 : 0.4)))
                pause(0.3)
            }
            return prayerFitsReadingArea(element)
        }
        let letteringHelp = app.staticTexts["appearance-lettering-explanation"].firstMatch
        let sizeLabel = language == "ur" ? "مطالعے کے متن کا سائز" : "Reader Text Size"
        let fontLabel = language == "ur" ? "اردو نستعلیق میں" : "Urdu in Nastaliq"
        let choices = language == "ur" ? ["چھوٹا", "معیاری", "بڑا", "بہت بڑا"] : ["Small", "Standard", "Large", "Extra Large"]
        selectTab(4)
        guard seek("settings-appearance") else { return }
        let sizeMenu = app.buttons["appearance-reader-size"].firstMatch
        for (index, choice) in choices.enumerated() {
            guard tap(sizeMenu), tap(app.buttons[choice].firstMatch) else {
                XCTFail("Reader size choice missing: \(choice)"); return
            }
            expectation(for: NSPredicate(format: "value == %@", choice), evaluatedWith: sizeMenu)
            waitForExpectations(timeout: 10)
            if (sizeMenu.value as? String) != choice {
                let diagnostic = XCTAttachment(string: app.debugDescription)
                diagnostic.name = "reader-size-selection-\(index)"
                diagnostic.lifetime = .keepAlways
                add(diagnostic)
            }
            shot("reading-size-\(index)")
        }
        for enabled in [false, true] {
            let toggle = app.switches[fontLabel].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 10))
            let value = enabled ? "1" : "0"
            if (toggle.value as? String) != value {
                // SwiftUI exposes the labelled row as a Switch as well as the
                // actual UISwitch. The row midpoint is empty space, not the
                // control. Tap the visible switch at the trailing (RTL-aware)
                // edge; keep the value assertion below to verify the mutation.
                toggle.coordinate(withNormalizedOffset: CGVector(
                    dx: language == "ur" ? 0.125 : 0.875, dy: 0.5
                )).tap()
            }
            expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: toggle)
            waitForExpectations(timeout: 10)
            shot("reading-font-setting-\(enabled)")
            XCTAssertTrue(revealFully(letteringHelp), "The complete lettering explanation must scroll above the tab bar")
            shot("reading-font-setting-footer-\(enabled)")
            goBack()
            selectTab(0)
            guard seek("quick-tool-hands.and.sparkles") else { return }
            shot("reading-font-duas-\(enabled)")
            let firstCitation = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "2:127")).firstMatch
            XCTAssertTrue(revealFully(firstCitation), "The first dua citation must be fully reachable above the tab bar")
            shot("reading-font-duas-body-\(enabled)")
            goBack()
            selectTab(4)
            guard seek("settings-appearance") else { return }
        }
        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons.firstMatch.waitForExistence(timeout: 180))
        closePopup()
        selectTab(4)
        guard seek("settings-appearance") else { return }
        XCTAssertEqual(app.buttons["appearance-reader-size"].firstMatch.value as? String, choices[3])
        XCTAssertEqual(app.switches[fontLabel].firstMatch.value as? String, "1")
        shot("reading-settings-relaunch")
    }

    /// Real AVPlayer recitation; no injected player state or synthetic ayah changes.
    private func audioFollowTour() {
        let pauseLabel = (language == "ur" ? "روکیں" : "Pause")
        let parah = language == "ur" ? "پارہ" : "Parah"
        let ayahWord = language == "ur" ? "آیت" : "Ayah"
        selectTab(1)
        guard tap(button("Quran")), tap(app.buttons[parah].firstMatch) else {
            XCTFail("Quran Parah selector missing"); return
        }
        let row = app.buttons["\(parah) 2, Al-Baqara, \(ayahWord) 142"]
        guard tap(row) else { XCTFail("Parah 2 missing"); return }
        XCTAssertTrue(app.navigationBars["Al-Baqara"].waitForExistence(timeout: 20))
        let first = app.buttons["quran-ayah-play-142"]
        guard tap(first) else { XCTFail("Ayah 142 playback control missing"); return }
        let next = app.buttons["quran-ayah-play-143"]
        expectation(for: NSPredicate(format: "label == %@", pauseLabel), evaluatedWith: next)
        waitForExpectations(timeout: 180)
        XCTAssertTrue(next.isHittable, "Playing ayah 143 must be brought into view")
        shot("audio-follow-next-ayah")
        guard tap(next) else { XCTFail("Playing ayah pause is not reachable"); return }
        expectation(for: NSPredicate(format: "label != %@", pauseLabel), evaluatedWith: next)
        waitForExpectations(timeout: 10)

        // Move away while paused, then resume through the main listening control.
        guard tap(app.buttons[(language == "ur" ? "مطالعے کے اختیارات" : "Reader options")].firstMatch),
              tap(app.buttons[(language == "ur" ? "آیت پر جائیں" : "Go to ayah")].firstMatch) else {
            XCTFail("Reader go-to control missing"); return
        }
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let field = alert.textFields.firstMatch
        field.tap(); field.typeText("1")
        guard tap(alert.buttons[(language == "ur" ? "جائیں" : "Go")]) else { XCTFail("Go action missing"); return }
        for _ in 0..<5 {
            if app.buttons["quran-listen-toggle"].isHittable { break }
            app.swipeDown()
        }
        guard tap(app.buttons["quran-listen-toggle"]) else { XCTFail("Resume control missing"); return }
        expectation(for: NSPredicate(format: "hittable == true AND label == %@", pauseLabel), evaluatedWith: next)
        waitForExpectations(timeout: 15)
        shot("audio-follow-resume")

        // Audio continues while another tab is selected and while the app is backgrounded.
        selectTab(0)
        pause(3)
        selectTab(1)
        assertPlayingAyahVisible(pauseLabel: pauseLabel)
        shot("audio-follow-tab-return")
        XCUIDevice.shared.press(.home)
        pause(5)
        app.activate()
        XCTAssertTrue(app.tabBars.buttons.firstMatch.waitForExistence(timeout: 20))
        assertPlayingAyahVisible(pauseLabel: pauseLabel)
        shot("audio-follow-foreground")
        let active = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "quran-ayah-play-", pauseLabel)).firstMatch
        guard tap(active) else { XCTFail("Final pause unavailable"); return }
    }

    private func assertPlayingAyahVisible(pauseLabel: String) {
        let active = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "quran-ayah-play-", pauseLabel)).firstMatch
        XCTAssertTrue(active.waitForExistence(timeout: 10), "Recitation must still be active")
        expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: active)
        waitForExpectations(timeout: 15)
        XCTAssertGreaterThanOrEqual(active.frame.minY, app.navigationBars.firstMatch.frame.maxY)
        XCTAssertLessThanOrEqual(active.frame.maxY, app.tabBars.firstMatch.frame.minY)
    }

    private func settingsTour() {
        selectTab(4)
        for entry in ["location", "prayerCalculation", "notifications", "appearance", "hijriCalendar", "contentStorage", "privacy"] {
            scrollToTop()
            if seek("settings-" + entry) {
                shot("settings-" + entry)
                scrollShots("settings-" + entry, count: entry == "notifications" ? 4 : 2)
                goBack()
            }
        }
    }

    /// Uses the production history card with nine in-memory records, never the user's store.
    private func populatedHistoryTour() {
        let history = language == "ur" ? "آپ کے گزشتہ 3 ماہ" : "Your last 3 months"
        let showAll = language == "ur" ? "تمام نشستیں دکھائیں" : "Show all sessions"
        let showRecent = language == "ur" ? "حالیہ نشستیں دکھائیں" : "Show recent sessions"
        let ninth = language == "ur" ? "9 منٹ" : "9 min"
        XCTAssertTrue(app.buttons[history].waitForExistence(timeout: 180))
        XCTAssertFalse(app.buttons[showAll].exists, "History must start collapsed")
        XCTAssertFalse(app.staticTexts[ninth].exists)
        shot("history-populated-collapsed")
        guard seek(history) else { return }
        XCTAssertFalse(app.staticTexts[ninth].exists, "Recent history must limit the list to seven sessions")
        guard seek(showAll) else { return }
        let last = app.staticTexts[ninth]
        for _ in 0..<8 {
            if last.exists && last.isHittable { break }
            app.swipeUp(); pause(0.5)
        }
        XCTAssertTrue(last.exists && last.isHittable, "Show all must expose the ninth session")
        shot("history-populated-all")
        guard seek(showRecent) else { return }
        XCTAssertFalse(last.exists, "Show recent must remove the older rows again")
        scrollToTop()
        guard seek(history) else { return }
        XCTAssertFalse(app.buttons[showAll].exists, "The expanded history must collapse again")
        XCTAssertFalse(last.exists)
        shot("history-populated-recollapsed")
    }

    /// Actual contextual entry points, not a direct test-only destination.
    /// The fresh CI simulator has no personal records; this tour never starts a timer.
    private func contextualResourcesTour() {
        // Personal Zikr is on the Zikr tab (it left Today on 8 December 2026).
        selectTab(2)
        guard seek("personal-zikr-entry") else { return }
        let personalTitle = language == "ur" ? "آپ کا روزانہ ذاتی ذکر" : "Your Daily Personal Zikr"
        XCTAssertTrue(app.navigationBars[personalTitle].waitForExistence(timeout: 10))
        contextualGuideRoundTrip(origin: "personal")
        XCTAssertTrue(app.navigationBars[personalTitle].exists)

        let history = language == "ur" ? "آپ کے گزشتہ 3 ماہ" : "Your last 3 months"
        let explanation = language == "ur"
            ? "ہر نمایاں دن وہ دن ہے جب آپ نے ذکر کے لیے وقت نکالا۔"
            : "Every filled day is time you made for Zikr."
        XCTAssertFalse(app.staticTexts[explanation].exists, "History should begin collapsed")
        guard seek(history) else { return }
        XCTAssertTrue(app.staticTexts[explanation].waitForExistence(timeout: 5))
        shot("resources-history-expanded")
        // Keep the visible disclosure in place; only move upward if it is off screen.
        let historyButton = app.buttons[history]
        for _ in 0..<8 {
            if historyButton.exists && historyButton.isHittable { break }
            app.swipeDown()
            pause(0.5)
        }
        guard tap(historyButton) else {
            XCTFail("The expanded history disclosure must remain reachable")
            shot("missing-history-collapse")
            return
        }
        pause(1)
        XCTAssertFalse(app.staticTexts[explanation].exists, "History must collapse again")
        shot("resources-history-collapsed")
        goBack()

        selectTab(2)
        scrollToTop()
        guard seek("zikr-tasbih") else { return }
        let originTitle = app.navigationBars.firstMatch.identifier
        contextualGuideRoundTrip(origin: "tasbih")
        XCTAssertEqual(app.navigationBars.firstMatch.identifier, originTitle, "Back must return to Tasbih")
        shot("resources-tasbih-return")
    }

    /// The actual Halqah detail view, with local HTTP responses and no live account.
    /// The real schedule controls use an isolated transport; no production writes.
    private func directoryDetailTour() {
        let old = app.staticTexts["Before refresh"]
        let fresh = app.staticTexts["After refresh"]
        let error = app.staticTexts["directory-detail-error"]
        let count = app.staticTexts["directory-removal-requests"]
        let role = app.buttons["directory-role-admin"]
        guard old.waitForExistence(timeout: 180) else { XCTFail("Missing directory detail fixture"); return }
        // SwiftUI propagates the identifier to the decorative background too.
        // Select the actual scrolling Form rather than its first descendant.
        let form = app.collectionViews.matching(identifier: "directory-detail-form").firstMatch
        let reads = app.staticTexts["directory-read-requests"]
        guard form.waitForExistence(timeout: 10), reads.waitForExistence(timeout: 10) else {
            XCTFail("Directory form or request diagnostic missing"); return
        }
        func refresh(expectedReads: String) -> Bool {
            // The Form frame extends behind the navigation bar. Start inside
            // its visible content, not at the old 12% point under that bar.
            form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
                .press(forDuration: 0.15, thenDragTo: form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82)))
            let sent = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expectedReads), object: reads)
            guard XCTWaiter.wait(for: [sent], timeout: 15) == .completed else {
                shot("directory-refresh-not-sent")
                let hierarchy = XCTAttachment(string: app.debugDescription)
                hierarchy.name = "directory-refresh-hierarchy-" + language
                hierarchy.lifetime = .keepAlways
                add(hierarchy)
                XCTFail("Form pull must send exactly the expected directory request")
                return false
            }
            return true
        }
        XCTAssertEqual(reads.label, "0")
        guard refresh(expectedReads: "1"), error.waitForExistence(timeout: 20) else {
            XCTFail("Refresh failure must be visible"); return
        }
        XCTAssertTrue(old.exists, "Refresh failure must retain confirmed membership")
        shot("directory-refresh-failed")
        guard refresh(expectedReads: "2"), fresh.waitForExistence(timeout: 20) else {
            XCTFail("Successful refresh must update membership"); return
        }
        XCTAssertFalse(old.exists)
        XCTAssertFalse(error.exists)
        shot("directory-refresh-updated")
        let removeMenu = language == "ur" ? "حلقے سے ہٹائیں" : "Remove from the Halqah"
        let cancel = language == "ur" ? "منسوخ کریں" : "Cancel"
        func showConfirmation() -> Bool {
            guard tap(role), tap(app.buttons[removeMenu]) else { return false }
            return app.alerts.firstMatch.waitForExistence(timeout: 10)
        }
        XCTAssertEqual(count.label, "0")
        guard showConfirmation() else { XCTFail("Removal confirmation missing"); return }
        shot("directory-removal-confirmation")
        guard tap(app.alerts.buttons[cancel]) else { XCTFail("Confirmation Cancel missing"); return }
        XCTAssertEqual(count.label, "0", "Cancel must not remove membership")
        XCTAssertTrue(fresh.exists)
        guard showConfirmation() else { XCTFail("Removal must remain available after Cancel"); return }
        let confirm = app.alerts.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Audit member")).firstMatch
        guard tap(confirm) else { XCTFail("Named removal action missing"); return }
        XCTAssertTrue(error.waitForExistence(timeout: 20), "Failed removal must show an error")
        XCTAssertEqual(count.label, "1")
        XCTAssertTrue(fresh.exists, "Failed removal must retain membership")
        shot("directory-removal-failed")
        guard showConfirmation(), tap(confirm) else { XCTFail("Removal retry unavailable"); return }
        XCTAssertTrue(fresh.waitForNonExistence(timeout: 20), "Successful removal must update the detail")
        XCTAssertEqual(count.label, "2", "Only explicit confirmations may send removal requests")
        XCTAssertFalse(error.exists)
        shot("directory-removal-complete")
    }

    private func pictureRefreshTour() {
        let count = app.staticTexts["picture-list-request-count"]
        XCTAssertTrue(count.waitForExistence(timeout: 20))
        expectation(for: NSPredicate(format: "label == %@", "1"), evaluatedWith: count)
        waitForExpectations(timeout: 15)
        // Two editor dismissals must coalesce while the first GET is held.
        for _ in 0..<2 {
            guard tap(app.buttons["daily-picture-add"]) else { XCTFail("Add picture missing"); return }
            XCTAssertTrue(app.buttons["daily-picture-editor-cancel"].waitForExistence(timeout: 10))
            guard tap(app.buttons["daily-picture-editor-cancel"]) else { XCTFail("Editor Cancel missing"); return }
            XCTAssertTrue(app.buttons["daily-picture-add"].waitForExistence(timeout: 10))
            expectation(for: NSPredicate(format: "exists == false"),
                        evaluatedWith: app.buttons["daily-picture-editor-cancel"])
            waitForExpectations(timeout: 10)
        }
        XCTAssertEqual(count.label, "1", "List requests must not overlap")
        shot("picture-refresh-held-after-editor")
        guard tap(app.buttons["release-picture-list"]) else { XCTFail("Release fixture missing"); return }
        XCTAssertTrue(app.staticTexts["Fresh picture list"].waitForExistence(timeout: 15),
                      "Closing the editor must trigger a fresh list after the older request")
        XCTAssertEqual(count.label, "2", "Pending refreshes should coalesce")
        XCTAssertFalse(app.staticTexts["Older picture list"].exists)
        shot("picture-refresh-new-list")
    }

    private func playbackChoicesTour() {
        let route = app.buttons["autoplay-choices"]
        let expand = app.buttons["autoplay-expand-videos"]
        func reveal(_ element: XCUIElement, upward: Bool = true) -> Bool {
            for _ in 0..<22 {
                if element.exists && element.isHittable { return true }
                if upward { app.swipeUp() } else { app.swipeDown() }
                pause(0.25)
            }
            return element.exists && element.isHittable
        }
        guard route.waitForExistence(timeout: 180), reveal(route), tap(route) else {
            XCTFail("Scheduled playback choices must open"); return
        }
        guard expand.waitForExistence(timeout: 15), reveal(expand) else {
            XCTFail("Older videos need a visible expansion control"); return
        }
        XCTAssertTrue(expand.label.contains("45"), "Show all must display the full returned count")
        shot("playback-choices-collapsed")
        guard tap(expand) else { XCTFail("Show all unavailable"); return }
        for index in [21, 45] {
            let choice = app.buttons[String(format: "autoplay-choice-past%07d", index)]
            guard reveal(choice), tap(choice) else {
                XCTFail("Returned video \(index) must be selectable"); return
            }
            XCTAssertTrue(route.waitForExistence(timeout: 15))
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Audit video \(index)")).firstMatch.exists,
                          "The editor must retain the selected title")
            shot("playback-selected-\(index)")
            guard reveal(route), tap(route), reveal(choice) else {
                XCTFail("Later selection must remain reachable on reopening"); return
            }
            XCTAssertTrue(choice.isSelected)
            shot("playback-reopened-\(index)")
        }
        guard reveal(expand, upward: false), tap(expand) else {
            XCTFail("Expanded list must collapse"); return
        }
        XCTAssertTrue(expand.label.contains("45"))
        shot("playback-collapsed-with-selection")
        goBack()
        XCTAssertTrue(route.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Audit video 45")).firstMatch.exists)
        guard reveal(route), tap(route) else { XCTFail("Picker must reopen after collapse"); return }
        let last = app.buttons["autoplay-choice-past0000045"]
        XCTAssertTrue(reveal(last))
        XCTAssertTrue(last.isSelected, "Collapsing must preserve the selection")
        shot("playback-final-selection")
        goBack()
    }

    private func recordingLibraryTour() {
        let recording = app.buttons[language == "ur" ? "ریکارڈنگ" : "Recording"].firstMatch
        guard recording.waitForExistence(timeout: 180), tap(recording) else {
            XCTFail("Recording source must be available"); return
        }
        let remove = app.buttons["recording-delete-remove"]
        let keep = app.buttons["recording-delete-keep"]
        let count = app.staticTexts["recording-removal-requests"]
        let failure = app.staticTexts["recording-library-action-error"]
        let retry = app.buttons["recording-library-retry"]
        func reveal(_ element: XCUIElement) -> Bool {
            for _ in 0..<12 {
                if element.exists && element.isHittable { return true }
                app.swipeUp(); pause(0.3)
            }
            return element.exists && element.isHittable
        }
        guard remove.waitForExistence(timeout: 30), reveal(remove) else {
            XCTFail("Populated recording library did not load"); return
        }
        XCTAssertTrue(keep.exists)
        XCTAssertEqual(count.label, "0")
        shot("recordings-populated")
        let cancel = app.alerts.buttons[language == "ur" ? "منسوخ کریں" : "Cancel"]
        let confirm = app.alerts.buttons[language == "ur" ? "حذف کریں" : "Delete"]
        func openConfirmation() -> Bool {
            guard reveal(remove), tap(remove) else { return false }
            return confirm.waitForExistence(timeout: 10)
        }
        guard openConfirmation() else { XCTFail("Recording delete confirmation missing"); return }
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Audit recording remove")).firstMatch.exists)
        shot("recordings-confirmation")
        guard tap(cancel) else { XCTFail("Explicit Cancel missing"); return }
        XCTAssertEqual(count.label, "0", "Cancel must not delete a recording")
        XCTAssertTrue(remove.exists)
        guard openConfirmation(), tap(confirm) else { XCTFail("Recording delete not repeatable"); return }
        XCTAssertTrue(failure.waitForExistence(timeout: 15), "Failed deletion must show visible feedback")
        XCTAssertTrue(failure.isHittable, "Error feedback must not be below the visible recording list")
        shot("recordings-delete-failed")
        let okay = app.alerts.buttons[language == "ur" ? "ٹھیک ہے" : "OK"]
        guard tap(okay) else { XCTFail("Deletion error must be dismissible"); return }
        XCTAssertTrue(remove.exists, "Failed DELETE must retain the recording")
        XCTAssertTrue(keep.exists)
        XCTAssertEqual(count.label, "1")
        guard openConfirmation(), tap(confirm) else { XCTFail("Recording retry not available"); return }
        XCTAssertTrue(remove.waitForNonExistence(timeout: 20), "Successful delete must remove row even if reload fails")
        XCTAssertTrue(retry.waitForExistence(timeout: 15), "Failed library reload needs Retry")
        XCTAssertTrue(keep.exists, "Other recordings must remain available")
        XCTAssertFalse(failure.exists)
        XCTAssertEqual(count.label, "2")
        shot("recordings-deleted-refresh-failed")
        guard reveal(retry), tap(retry) else { XCTFail("Library retry unreachable"); return }
        XCTAssertTrue(retry.waitForNonExistence(timeout: 15))
        XCTAssertTrue(keep.exists)
        XCTAssertFalse(remove.exists)
        XCTAssertEqual(count.label, "2", "Refresh retry must not send another deletion")
        shot("recordings-refresh-recovered")
        // This isolated fixture rejects session POSTs: no real broadcast occurs.
        let choice = app.buttons["recording-choice-keep"]
        guard reveal(choice), tap(choice) else { XCTFail("Retained recording must remain selectable"); return }
        let start = app.buttons["session-start-action"]
        for attempt in 1...2 {
            guard reveal(start), start.isEnabled, tap(start) else {
                XCTFail("Session start must remain available for retry"); return
            }
            XCTAssertTrue(failure.waitForExistence(timeout: 15))
            XCTAssertTrue(failure.isHittable, "Session failure must be visible")
            shot("recordings-start-failed-\(attempt)")
            guard tap(okay) else { XCTFail("Session error must be dismissible"); return }
            XCTAssertTrue(start.exists, "Failed start must retain the editor")
            XCTAssertEqual(count.label, "2", "Starting a session must not delete recordings")
        }

    }

    private func halqahScheduleTour() {
        let meetingLabel = language == "ur" ? "میٹنگ منسوخ کریں" : "Cancel meeting"
        let zikrLabel = language == "ur" ? "یہ وقت ہٹائیں" : "Remove this time"
        let cancelLabel = language == "ur" ? "منسوخ کریں" : "Cancel"
        let okayLabel = language == "ur" ? "ٹھیک ہے" : "OK"
        let count = app.staticTexts["audit-schedule-removal-requests"]
        func reveal(_ element: XCUIElement) -> Bool {
            for _ in 0..<16 {
                if element.exists && element.isHittable { return true }
                app.swipeUp()
                pause(0.3)
            }
            return element.exists && element.isHittable
        }
        for role in ["member", "admin"] {
            let entry = app.buttons["halqah-audit-" + role]
            guard entry.waitForExistence(timeout: 180), tap(entry) else { XCTFail("Missing fixture entry"); return }
            let posts = app.descendants(matching: .any).matching(identifier: "halqah-detail-posts").firstMatch
            guard posts.waitForExistence(timeout: 30) else { XCTFail("Schedule fixture did not load"); return }
            if role == "member" {
                for label in [zikrLabel, meetingLabel] {
                    XCTAssertFalse(app.buttons[label].exists, "Members must not see removal controls")
                }
                XCTAssertTrue(reveal(app.staticTexts["Audit meeting"].firstMatch))
                XCTAssertFalse(app.buttons[meetingLabel].exists)
                XCTAssertFalse(app.buttons[zikrLabel].exists)
                XCTAssertEqual(count.label, "0")
                shot("schedule-member")
                goBack()
                continue
            }
            for (index, label) in [zikrLabel, meetingLabel].enumerated() {
                let remove = app.buttons[label]
                guard reveal(remove), tap(remove) else { XCTFail("Missing schedule removal action"); return }
                let confirm = app.alerts.buttons[label]
                guard confirm.waitForExistence(timeout: 10) else { XCTFail("Missing confirmation"); return }
                XCTAssertTrue(app.alerts.staticTexts[index == 0 ? "Audit recurring Zikr" : "Audit meeting"].exists,
                              "Confirmation must identify the selected schedule")
                shot("schedule-\(index)-confirmation")
                guard tap(app.alerts.buttons[cancelLabel]) else { XCTFail("Missing Cancel"); return }
                XCTAssertEqual(count.label, String(index * 2), "Cancel must send no request")
                guard tap(remove), tap(confirm) else { XCTFail("Confirmation not repeatable"); return }
                let okay = app.alerts.buttons[okayLabel]
                guard okay.waitForExistence(timeout: 15) else { XCTFail("Failed removal must show feedback"); return }
                XCTAssertEqual(count.label, String(index * 2 + 1))
                shot("schedule-\(index)-failure")
                guard tap(okay) else { XCTFail("Missing failure acknowledgment"); return }
                XCTAssertTrue(remove.exists, "Failed removal must retain the selected schedule")
                guard tap(remove), tap(confirm) else { XCTFail("Removal must allow retry"); return }
                XCTAssertTrue(remove.waitForNonExistence(timeout: 20))
                XCTAssertEqual(count.label, String(index * 2 + 2))
                if index == 0 { XCTAssertTrue(app.buttons[meetingLabel].exists, "Removing Zikr must retain the meeting") }
                shot("schedule-\(index)-removed")
            }
        }
    }

    private func halqahResourcesTour() {
        for role in ["member", "admin"] {
            let entry = app.buttons["halqah-audit-" + role]
            guard entry.waitForExistence(timeout: 180), tap(entry) else {
                XCTFail("Missing isolated Halqah entry"); return
            }
            let error = app.staticTexts["halqah-detail-error"]
            XCTAssertTrue(error.waitForExistence(timeout: 30), "First detail request must show the injected failure")
            XCTAssertTrue(app.buttons["method-of-zikr-shortcut"].isHittable,
                          "Newcomer resources must remain available when the Halqah cannot load")
            shot("halqah-" + role + "-error")
            guard tap(app.buttons["halqah-detail-retry"]) else {
                XCTFail("The Halqah error must offer Retry"); return
            }
            let posts = app.descendants(matching: .any).matching(identifier: "halqah-detail-posts").firstMatch
            XCTAssertTrue(posts.waitForExistence(timeout: 30), "Retry must load the real detail content")
            XCTAssertFalse(error.exists, "Successful retry must clear the error")
            shot("halqah-" + role + "-loaded")
            contextualGuideRoundTrip(origin: "halqah-" + role)
            XCTAssertTrue(app.buttons["method-of-zikr-shortcut"].waitForExistence(timeout: 10),
                          "Back must return to the same Halqah detail")
            shot("halqah-" + role + "-return")
            inspectAnnouncementRemoval(role: role)
            goBack()
            XCTAssertTrue(entry.waitForExistence(timeout: 10), "Back must return to the fixture list")
        }
    }

    private func inspectAnnouncementRemoval(role: String) {
        let post = app.staticTexts["Audit announcement"]
        for _ in 0..<12 {
            if post.exists && post.isHittable { break }
            app.swipeUp()
            pause(0.3)
        }
        guard post.exists && post.isHittable else {
            XCTFail("Fixture announcement must be readable"); return
        }
        let removeLabel = language == "ur" ? "ہٹائیں" : "Remove"
        let cancelLabel = language == "ur" ? "منسوخ کریں" : "Cancel"
        let okayLabel = language == "ur" ? "ٹھیک ہے" : "OK"
        let count = app.staticTexts["audit-removal-requests"]
        XCTAssertEqual(count.label, "0")
        if role == "member" {
            XCTAssertFalse(app.buttons[removeLabel].exists, "Members cannot remove announcements")
            return
        }
        let remove = app.buttons[removeLabel]
        for _ in 0..<4 {
            if remove.exists && remove.isHittable { break }
            app.swipeUp()
        }
        shot("halqah-removal-before-tap")
        guard tap(remove) else {
            XCTFail("Announcement Remove must be reachable"); return
        }
        let cancel = app.buttons[cancelLabel]
        let cancelAppeared = cancel.waitForExistence(timeout: 10)
        shot("halqah-removal-after-tap")
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "halqah-removal-presentation-" + language
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        guard cancelAppeared, tap(cancel) else {
            XCTFail("Removal confirmation must offer Cancel"); return
        }
        XCTAssertEqual(count.label, "0", "Cancel must send no mutation")
        XCTAssertTrue(post.exists)
        guard tap(remove) else { XCTFail("Removal must remain available after Cancel"); return }
        shot("halqah-removal-confirmation")
        let confirm = onScreen(app.alerts.buttons.matching(NSPredicate(format: "label == %@", removeLabel)))
        guard tap(confirm) else { XCTFail("Explicit removal confirmation missing"); return }
        let okay = app.alerts.buttons[okayLabel]
        guard okay.waitForExistence(timeout: 15) else { XCTFail("Injected removal failure must be visible"); return }
        XCTAssertEqual(count.label, "1")
        shot("halqah-removal-failure")
        guard tap(okay) else { XCTFail("Failure acknowledgment missing"); return }
        XCTAssertTrue(post.exists, "Failed removal must retain the post")
        guard tap(remove), tap(confirm) else { XCTFail("Removal must be retryable"); return }
        XCTAssertTrue(post.waitForNonExistence(timeout: 20), "Confirmed retry must refresh the announcement list")
        XCTAssertEqual(count.label, "2", "Only the two confirmed attempts may mutate")
        shot("halqah-removal-complete")
    }

    /// Real history/attendance screens with local transport, including recoverable failures.
    /// Our Sheikh's live stage and the lines naming who leads the Zikr, under
    /// both cards in the centre (owner 2026-12-08): first while nobody is named
    /// (nothing shown rather than a guess, the space kept), then each leader
    /// the platform names. The Listen button stays where it was, so the lines
    /// coming and going never move the stage. Our Sheikh's stage has no chat
    /// (owner 2026-12-10), though the fixture still sends a message.
    private func leaderTour() {
        let listen = app.buttons["stage-listen-live"]
        let leader = app.descendants(matching: .any).matching(identifier: "stage-leader").firstMatch
        guard listen.waitForExistence(timeout: 180) else {
            shot("leader-no-stage")
            XCTFail("Our Sheikh's live stage did not open"); return
        }
        pause(3)
        XCTAssertFalse(leader.exists, "Lines were shown before the platform named a leader")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "stage-chat").firstMatch.exists,
                       "Our Sheikh's stage must show no chat")
        XCTAssertFalse(app.staticTexts["Stage audit member"].exists, "A chat message was shown on Our Sheikh's stage")
        let place = listen.frame.minY
        shot("leader-none")
        let launched = app.launchArguments
        for key in ["sheikh", "ghazi-faiz", "haleem"] {
            app.terminate()
            app.launchArguments = launched + ["--uitesting-leader", key]
            app.launch()
            guard leader.waitForExistence(timeout: 60) else {
                shot("leader-\(key)-missing")
                XCTFail("No lines for \(key)"); continue
            }
            pause(3)
            XCTAssertEqual(listen.frame.minY, place, accuracy: 1, "The lines moved the stage for \(key)")
            shot("leader-\(key)")
        }
    }

    private func sheikhStageTour() {
        let lead = language == "ur" ? "ذکر کروائیں" : "Lead Zikr"
        let first = language == "ur" ? "پہلا لطیفہ" : "1st Latifa"
        let retry = language == "ur" ? "رکی ہوئی کارروائی دوبارہ کریں" : "Retry pending action"
        let add = language == "ur" ? "مراقبہ شامل کریں" : "Add Muraqaba"
        let name = language == "ur" ? "مراقبے کا نام" : "Muraqaba name"
        let save = language == "ur" ? "محفوظ کریں" : "Save"
        // Stage rows and the custom form extend below the viewport, especially
        // with Nastaliq and while the keyboard is open. Exercise real scrolling.
        func reveal(_ element: XCUIElement) -> Bool {
            for _ in 0..<10 {
                if element.exists && element.isHittable { return true }
                let scroll = app.scrollViews.firstMatch
                guard scroll.exists else { return false }
                scroll.swipeUp()
                pause(0.3)
            }
            return element.exists && element.isHittable
        }
        let admin = app.buttons["halqah-audit-admin"]
        guard admin.waitForExistence(timeout: 180), tap(admin), tap(app.buttons[lead]), tap(app.buttons[first]) else { XCTFail("Stage controls unavailable"); return }
        XCTAssertTrue(app.buttons[retry].waitForExistence(timeout: 15))
        shot("sheikh-stage-pending")
        guard tap(app.buttons[retry]) else { XCTFail("Pending action retry unavailable"); return }
        XCTAssertTrue(app.buttons[retry].waitForNonExistence(timeout: 15))
        shot("sheikh-stage-confirmed")
        guard reveal(app.buttons[add]), tap(app.buttons[add]), reveal(app.textFields[name]), tap(app.textFields[name]) else { XCTFail("Custom stage entry missing"); return }
        app.textFields[name].typeText("AuditMuraqaba")
        shot("sheikh-custom-stage-editing")
        let cancel = language == "ur" ? "منسوخ کریں" : "Cancel"
        guard tap(app.buttons[cancel]) else { XCTFail("Custom stage cancel unavailable above keyboard"); return }
        XCTAssertTrue(app.textFields[name].waitForNonExistence(timeout: 5))
        guard reveal(app.buttons[add]), tap(app.buttons[add]), app.textFields[name].waitForExistence(timeout: 5) else {
            XCTFail("Custom stage editor could not reopen"); return
        }
        XCTAssertTrue((app.textFields[name].value as? String)?.contains("AuditMuraqaba") == true, "Cancel must preserve the unsent draft")
        guard tap(app.textFields[name]) else { XCTFail("Custom stage field unreachable on return"); return }
        guard reveal(app.buttons[save]), tap(app.buttons[save]) else {
            shot("sheikh-custom-stage-save-unreachable")
            // The automatic UI snapshots only exported the application root.
            // Capture the actual hierarchy at failure to distinguish a covered
            // button, a disabled form and a changed accessibility label.
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "sheikh-custom-stage-save-hierarchy"
            hierarchy.lifetime = .keepAlways
            self.add(hierarchy)
            XCTFail("Custom stage save missing"); return
        }
        let editorRetry = app.buttons["sheikh-stage-editor-retry"]
        if editorRetry.waitForExistence(timeout: 3) {
            shot("sheikh-custom-stage-pending")
            if !tap(editorRetry) {
                // The periodic refresh can confirm the committed request and
                // dismiss the sheet while the screenshot is being captured.
                // A missing retry is valid only when that editor has closed;
                // the unique saved stage and announcement are checked below.
                guard app.textFields[name].waitForNonExistence(timeout: 5) else {
                    XCTFail("Saved stage retry unavailable while editor remains open"); return
                }
            }
        }
        XCTAssertTrue(app.textFields[name].waitForNonExistence(timeout: 20), "Confirmed stage must close its editor")
        XCTAssertTrue(app.buttons["AuditMuraqaba"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.buttons.matching(identifier: "AuditMuraqaba").count, 1, "Lost response must not duplicate the custom stage")
        guard reveal(app.buttons["AuditMuraqaba"]), tap(app.buttons["AuditMuraqaba"]) else { XCTFail("Saved custom stage is unreachable"); return }
        shot("sheikh-custom-stage")
        goBack()
        guard tap(app.buttons["halqah-audit-member"]) else { XCTFail("Member entry missing"); return }
        XCTAssertTrue(app.staticTexts["AuditMuraqaba"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons[lead].exists, "Members must not have broadcaster controls")
        shot("sheikh-member-stage")
    }

    private func halqahDuaRaceTour() {
        let retry = language == "ur" ? "دوبارہ کوشش کریں" : "Try again"
        let mark = language == "ur" ? "پڑھ لیا" : "Mark as read"
        let entry = app.buttons["halqah-audit-admin"]
        guard entry.waitForExistence(timeout: 180), tap(entry), tap(app.buttons[retry]) else {
            XCTFail("Dua race fixture failed to load"); return
        }
        guard tap(app.buttons[mark]) else { XCTFail("Mark action missing"); return }
        let failure = language == "ur" ? "یہ کام مکمل نہیں ہو سکا۔ اپنا انٹرنیٹ کنکشن دیکھ کر دوبارہ کوشش کریں۔" : "The action could not be completed. Check your connection and try again."
        XCTAssertTrue(app.staticTexts[failure].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons[mark].exists, "First rejected write must retain action")
        let list = app.collectionViews.firstMatch
        let surface = list.exists ? list : app.scrollViews.firstMatch
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
            .press(forDuration: 0.1, thenDragTo: surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        guard tap(app.buttons[mark]) else { XCTFail("Retry mark action missing"); return }
        XCTAssertTrue(app.buttons[mark].waitForNonExistence(timeout: 15))
        shot("dua-race-newer-read-state")
        guard tap(app.buttons["release-older-refresh"]) else { XCTFail("Release control missing"); return }
        XCTAssertTrue(app.buttons["Older response released"].waitForExistence(timeout: 15),
                      "Pull refresh must have captured an older pending response")
        XCTAssertFalse(app.buttons[mark].exists, "Older response must not restore unread state")
        XCTAssertTrue(app.staticTexts["Audit dua request"].exists)
        shot("dua-race-after-older-response")
    }

    private func halqahDuaRecoveryTour() {
        let retry = language == "ur" ? "دوبارہ کوشش کریں" : "Try again"
        let mark = language == "ur" ? "پڑھ لیا" : "Mark as read"
        let failure = language == "ur" ? "یہ کام مکمل نہیں ہو سکا۔ اپنا انٹرنیٹ کنکشن دیکھ کر دوبارہ کوشش کریں۔" : "The action could not be completed. Check your connection and try again."
        let entry = app.buttons["halqah-audit-admin"]
        guard entry.waitForExistence(timeout: 180), tap(entry), tap(app.buttons[retry]) else {
            XCTFail("Dua requests must recover from initial failure"); return
        }
        let request = app.staticTexts["Audit dua request"].firstMatch
        XCTAssertTrue(request.waitForExistence(timeout: 15))
        shot("dua-requests-loaded")
        guard tap(app.buttons[mark]) else { XCTFail("Unread request must offer Mark as read"); return }
        XCTAssertTrue(app.staticTexts[failure].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons[mark].exists, "Failed mark must retain unread state")
        shot("dua-mark-failed")
        guard tap(app.buttons[mark]) else { XCTFail("Mark retry missing"); return }
        XCTAssertTrue(app.buttons[retry].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons[mark].exists, "Confirmed mark must survive failed refresh")
        XCTAssertTrue(request.exists, "Failed refresh must retain populated content")
        shot("dua-confirmed-mark-refresh-failed")
        guard tap(app.buttons[retry]) else { XCTFail("Refresh retry missing"); return }
        XCTAssertTrue(app.buttons[retry].waitForNonExistence(timeout: 15))
        XCTAssertFalse(app.buttons[mark].exists)
        let list = app.collectionViews.firstMatch
        let refreshSurface = list.exists ? list : app.scrollViews.firstMatch
        XCTAssertTrue(refreshSurface.exists, "Dua requests must expose a scrolling surface")
        refreshSurface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
            .press(forDuration: 0.1, thenDragTo: refreshSurface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        XCTAssertTrue(app.buttons[retry].waitForExistence(timeout: 15), "Injected pull refresh failure must offer Retry")
        XCTAssertTrue(request.exists)
        XCTAssertFalse(app.buttons[mark].exists)
        shot("dua-pull-refresh-failed")
        guard tap(app.buttons[retry]), tap(button("Done")) else { XCTFail("Refresh or Done missing"); return }
        XCTAssertTrue(entry.waitForExistence(timeout: 15), "Done must return to fixture entry")
    }

    private func halqahHistoryTour() {
        let retry = language == "ur" ? "دوبارہ کوشش کریں" : "Try again"
        let delete = language == "ur" ? "حذف کریں" : "Delete"
        let cancel = language == "ur" ? "منسوخ کریں" : "Cancel"
        let failure = language == "ur" ? "یہ کام مکمل نہیں ہو سکا۔ اپنا انٹرنیٹ کنکشن دیکھ کر دوبارہ کوشش کریں۔" : "The action could not be completed. Check your connection and try again."
        for role in ["member", "admin"] {
            let entry = app.buttons["halqah-audit-" + role]
            guard entry.waitForExistence(timeout: 180), tap(entry) else {
                XCTFail("History entry missing"); return
            }
            let historyError = app.staticTexts["halqah-history-load-error"]
            XCTAssertTrue(historyError.waitForExistence(timeout: 15))
            shot("history-" + role + "-load-failure")
            guard tap(app.buttons[retry]) else {
                XCTFail("History must offer Retry after an injected load failure"); return
            }
            let first = app.staticTexts["Audit session 1"].firstMatch
            XCTAssertTrue(first.waitForExistence(timeout: 15))
            shot("history-" + role + "-loaded")
            XCTAssertFalse(historyError.exists, "Successful loading must clear its explanation")
            guard tap(first) else { XCTFail("Attendance entry missing"); return }
            let attendanceError = app.staticTexts["halqah-attendance-load-error"]
            XCTAssertTrue(attendanceError.waitForExistence(timeout: 15))
            shot("history-" + role + "-attendance-failure")
            guard tap(app.buttons[retry]) else {
                XCTFail("Attendance must offer Retry after an injected load failure"); return
            }
            XCTAssertTrue(app.staticTexts["Audit attendee 2"].waitForExistence(timeout: 15))
            XCTAssertFalse(attendanceError.exists)
            shot("history-" + role + "-attendees")
            goBack()
            let remove = app.buttons[delete + ": Audit session 1"]
            if role == "member" {
                XCTAssertFalse(remove.exists, "Read-only history must not expose Delete")
            } else {
                guard tap(remove), tap(app.buttons[cancel]) else { XCTFail("Delete Cancel missing"); return }
                XCTAssertTrue(first.exists, "Cancel must preserve the record")
                guard tap(remove), tap(app.buttons[delete]) else { XCTFail("Delete confirmation missing"); return }
                XCTAssertTrue(app.staticTexts[failure].waitForExistence(timeout: 15))
                XCTAssertTrue(first.exists, "Failed delete must preserve the record")
                shot("history-delete-failure")
                guard tap(remove), tap(app.buttons[delete]) else { XCTFail("Delete retry missing"); return }
                XCTAssertTrue(first.waitForNonExistence(timeout: 15), "Successful delete must remove the record")
                XCTAssertFalse(app.staticTexts[failure].exists)
                XCTAssertTrue(app.buttons[retry].waitForExistence(timeout: 15), "Injected refresh failure must offer Retry")
                XCTAssertTrue(historyError.exists, "Refresh failure must explain why Retry is shown")
                shot("history-confirmed-delete-refresh-failed")
                guard tap(app.buttons[retry]) else { XCTFail("Post-delete refresh Retry missing"); return }
                XCTAssertFalse(first.exists, "Refresh must not restore the deleted record")
            }
            let last = app.staticTexts["Audit session 9"].firstMatch
            let lastCell = app.cells.containing(.staticText, identifier: "Audit session 9").firstMatch
            func completeLastRowVisible() -> Bool {
                last.exists && last.isHittable && lastCell.exists
                    && lastCell.frame.minY >= app.navigationBars.firstMatch.frame.maxY
                    && lastCell.frame.maxY <= app.frame.maxY - 34
            }
            for _ in 0..<12 {
                if completeLastRowVisible() { break }
                app.swipeUp(); pause(0.3)
            }
            XCTAssertTrue(completeLastRowVisible(), "The entire last history row, including attendance, must be visible")
            shot("history-" + role + "-last-row")
            guard tap(button("Done")) else { XCTFail("History Done missing"); return }
            XCTAssertTrue(entry.waitForExistence(timeout: 15), "Done must return to the history entry")
        }
    }

    private func contextualGuideRoundTrip(origin: String) {
        scrollToTop()
        guard seek("method-of-zikr-shortcut") else { return }
        let guideTitle = language == "ur" ? "طریقۂ ذکر" : "Method of Zikr"
        XCTAssertTrue(app.navigationBars[guideTitle].waitForExistence(timeout: 10))
        let firstSection = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "method-guide-section-")).firstMatch
        if ProcessInfo.processInfo.environment["DI_SCREENSHOTS"] == "guide-recovery" {
            let error = app.staticTexts["method-guide-load-error"]
            XCTAssertTrue(error.waitForExistence(timeout: 30), "Injected read failure must be visible")
            XCTAssertFalse(firstSection.exists, "A failed load must not show stale guide content")
            shot("resources-" + origin + "-load-error")
            guard tap(app.buttons["method-guide-retry"]) else {
                XCTFail("Failed guide must offer Retry")
                return
            }
        }
        guard firstSection.waitForExistence(timeout: 30) else {
            XCTFail("The local Method of Zikr content must load before reviewing the guide")
            return
        }
        XCTAssertFalse(app.staticTexts["method-guide-load-error"].exists, "Successful retry must clear the error")
        shot("resources-" + origin + "-guide")
        let shajra = onScreen(app.buttons.matching(NSPredicate(
            format: "label CONTAINS %@", label("Chain of Transmission"))))
        let originalGuideY = shajra.frame.minY
        guard tap(shajra) else {
            XCTFail("The guide must expose its prominent Shajra shortcut")
            return
        }
        XCTAssertTrue(app.navigationBars[label("Shajra")].waitForExistence(timeout: 10))
        shot("resources-" + origin + "-shajra")
        goBack()
        XCTAssertTrue(app.navigationBars[guideTitle].exists, "Back must return to the guide")
        XCTAssertTrue(firstSection.exists, "Returning from Shajra must retain the loaded guide")
        XCTAssertFalse(app.staticTexts["method-guide-load-error"].exists)
        XCTAssertTrue(shajra.isHittable, "The Shajra shortcut must remain reachable after Back")
        XCTAssertEqual(shajra.frame.minY, originalGuideY, accuracy: 44,
                       "The guide must retain its position after returning from Shajra")
        shot("resources-" + origin + "-guide-return")
        if origin == "personal" {
            inspectCompleteMethodGuide()
        }
        goBack()
    }

    /// Traverse real content with overlapping captures, rather than treating
    /// a screenshot of the first card as coverage of the whole guide.
    private func inspectCompleteMethodGuide() {
        let sectionIDs = language == "ur"
            ? ["quotation", "opening", "tasbih", "istighfar", "shahadah", "taawwudh",
               "basmalah", "start", "latifa-1", "latifa-2", "latifa-3-5", "latifa-6",
               "latifa-7", "return", "rabitah", "conclusion"]
            : (1...6).map { "instruction-\($0)" }
        var unseen = Set(sectionIDs)
        let diagramLabel = language == "ur"
            ? "سامنے سے نظر آنے والا نمبر وار خاکہ:"
            : "Numbered diagram, viewed from the front:"
        let diagram = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", diagramLabel)).firstMatch
        let scroll = app.scrollViews.firstMatch
        guard scroll.exists else {
            XCTFail("Method guide must provide a scrollable reading surface")
            return
        }
        let top = app.navigationBars.firstMatch.frame.maxY
        let bottom = app.tabBars.firstMatch.exists
            ? app.tabBars.firstMatch.frame.minY : app.frame.maxY
        let viewport = CGRect(x: app.frame.minX, y: top,
                              width: app.frame.width, height: bottom - top)
        for step in 0..<32 {
            var sectionDiagnostics: [String] = []
            for id in unseen {
                // SwiftUI can expose a card identifier on several descendants.
                // An offscreen/zero-frame first match is not the visible card.
                let matches = app.descendants(matching: .any)
                    .matching(identifier: "method-guide-section-" + id).allElementsBoundByIndex
                sectionDiagnostics.append("\(id): " + matches.map {
                    "type=\($0.elementType.rawValue) frame=\($0.frame) label=\($0.label.prefix(80))"
                }.joined(separator: " | "))
                if matches.contains(where: { $0.frame.intersection(viewport).height > 44 }) {
                    unseen.remove(id)
                }
            }
            let diagnostic = XCTAttachment(string: "viewport=\(viewport)\n" + sectionDiagnostics.joined(separator: "\n"))
            diagnostic.name = "method-guide-section-frames-\(language)-\(step)"
            diagnostic.lifetime = .keepAlways
            add(diagnostic)
            shot("resources-personal-guide-depth-\(step)")
            if diagram.exists && viewport.contains(diagram.frame) {
                XCTAssertTrue(unseen.isEmpty,
                              "Guide sections never reached the viewport: \(unseen.sorted())")
                let footer = app.buttons["method-guide-shajra-footer"]
                for _ in 0..<5 {
                    if footer.exists && viewport.contains(footer.frame) { break }
                    scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70))
                        .press(forDuration: 0.05, thenDragTo:
                            scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
                }
                XCTAssertTrue(footer.exists && viewport.contains(footer.frame),
                              "The complete closing Shajra shortcut must be reachable")
                shot("resources-guide-closing-shajra")
                guard tap(footer) else { XCTFail("Closing Shajra shortcut must open"); return }
                XCTAssertTrue(app.navigationBars[label("Shajra")].waitForExistence(timeout: 10))
                goBack()
                XCTAssertTrue(footer.waitForExistence(timeout: 10))
                XCTAssertTrue(footer.isHittable, "Back must preserve the end-of-guide position")
                shot("resources-guide-closing-return")
                return
            }
            scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
                .press(forDuration: 0.05, thenDragTo:
                    scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.30)))
            pause(0.5)
        }
        XCTFail("The complete numbered diagram must be reachable below every guide section")
    }

    private func practiceTour() {
        selectTab(2)
        shot("practice-zikr")
        if seek("zikr-method") {
            shot("practice-method")
            scrollShots("practice-method", count: 3)
            goBack()
        }
        scrollToTop()
        if seek("zikr-tasbih") {
            shot("practice-tasbih")
            if seek("tasbih-new-counter") {
                shot("practice-counter-editor")
                _ = seek("tasbih-editor-cancel")
            }
            scrollToTop()
            if seek("personal-zikr-entry") {
                shot("practice-personal-zikr")
                scrollShots("practice-personal-zikr", count: 4)
                goBack()
            }
            goBack()
        }
    }

    /// The contextual guide must return to the teaching text without losing the reader's place.
    private func teachingResourcesTour() {
        openSilsila()
        guard seek("silsila-teachings"), seek("silsila-tasawwuf") else { return }
        let method = app.buttons["method-of-zikr-shortcut"]
        // Teaching articles can span many screens; traverse their real content.
        for _ in 0..<40 {
            if method.exists && method.isHittable { break }
            app.swipeUp()
            pause(0.3)
        }
        guard method.exists && method.isHittable else {
            shot("teaching-guide-missing")
            XCTFail("Tasawwuf must offer the Method of Zikr after its text")
            return
        }
        let originalY = method.frame.minY
        shot("teaching-before-guide")
        guard tap(method) else { XCTFail("Teaching guide could not open"); return }
        let section = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "method-guide-section-")).firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 30))
        // Existence precedes the entrance animation; capture settled text contrast.
        pause(2)
        XCTAssertFalse(app.staticTexts["method-guide-load-error"].exists)
        shot("teaching-guide-settled")
        goBack()
        expectation(for: NSPredicate(format: "exists == true AND hittable == true"), evaluatedWith: method)
        waitForExpectations(timeout: 15)
        pause(2)
        shot("teaching-after-guide")
        XCTAssertEqual(method.frame.minY, originalY, accuracy: 44,
                       "Returning from the guide must preserve the article's reading position")
    }

    private func silsilaTour() {
        openSilsila()
        for category in ["aboutSilsila", "sheikhAbdulQadeerAwan", "sheikhMuhammadAkramAwan", "shajra"] {
            scrollToTop()
            if seek("silsila-" + category) {
                shot("silsila-" + category)
                scrollShots("silsila-" + category, count: 2)
                goBack()
            }
        }
        scrollToTop()
        if seek("silsila-teachings") {
            for category in ["tasawwuf", "tazkiyahNafs", "zikrAllah", "baiat", "methodOfZikr"] {
                scrollToTop()
                if seek("silsila-" + category) {
                    shot("teaching-" + category)
                    scrollShots("teaching-" + category, count: 2)
                    goBack()
                }
            }
            goBack()
        }
    }

    private func auditTour() {
        selectTab(0)
        shot("audit-today")
        // Personal Zikr is on the Zikr tab (it left Today on 8 December 2026).
        selectTab(2)
        if seek("personal-zikr-entry") {
            shot("audit-personal-zikr")
            let shajra = app.buttons["personal-zikr-shajra"]
            XCTAssertTrue(shajra.waitForExistence(timeout: 10))
            XCTAssertGreaterThanOrEqual(shajra.frame.height, 44)
            if seek("personal-zikr-shajra") {
                shot("audit-inline-shajra")
                scrollShots("audit-inline-shajra", count: 1)
            }
            goBack()
        }
        openSilsila()
        if seek("silsila-teachings") {
            shot("audit-teachings")
            if seek("silsila-tasawwuf") {
                pause(3)
                shot("audit-article")
                scrollShots("audit-article", count: 2)
                goBack()
            }
            goBack()
        }
        selectTab(4)
        scrollToTop()
        if seek("settings-about") {
            shot("audit-about")
            scrollShots("audit-about", count: 1)
            goBack()
        }
    }

    /// Phase 1 as everyone sees it: the one Zikr card; More in place of the
    /// Halqah tab, which is the settings, About Darul Irfan App first with the
    /// admins' way in on its page; and the person's own practice, which More
    /// listed until December 2026, from Today: Self-accountability and its
    /// list in All tools, My Day on its orb. Then the same app for an account
    /// that is offered the full app: the switch at the end of Settings, off
    /// and on.
    private func phaseOneTour() {
        selectTab(2)
        pause(4)
        shot("zikr")

        selectTab(4)
        pause(3)
        shot("more")
        XCTAssertTrue(app.buttons["settings-about"].exists, "Phase 1 opens More on the settings, About Darul Irfan App first")
        scrollShots("more", count: 1)
        scrollToTop()

        // The admins' way in: the last row of About Darul Irfan App.
        if seek("settings-about") {
            if seek("about-admin-sign-in") {
                pause(3)
                shot("admin-sign-in")
                goBack()
            }
            // The row is the page's last: show it clear of the tab bar.
            app.swipeUp()
            pause(1)
            shot("about-admin-row")
            goBack()
        }

        // The person's own practice, from Today: Self-accountability in All
        // tools, and My Day on its orb.
        selectTab(0)
        scrollToTop()
        if seek("quick-tool-square.grid.2x2") {
            shot("tools")
            if seek("tool-checkmark.seal") {
                shot("self-accountability")
                // Two marks, so the count, the month and its totals have
                // something to show. The marks are this simulator's own file:
                // only a practice that is not marked yet is tapped.
                for identifier in ["practice-online-zikr", "practice-tahajjud"] {
                    let practice = app.buttons[identifier]
                    if practice.waitForExistence(timeout: 5), practice.isHittable, !practice.isSelected {
                        practice.tap()
                        pause(0.5)
                    }
                }
                shot("self-accountability-marked")
                scrollShots("self-accountability", count: 2)
                scrollToTop()
                if tap(app.buttons["self-accountability-edit"]) {
                    pause(2)
                    shot("self-accountability-list")
                    scrollShots("self-accountability-list", count: 1)
                    if !tap(app.buttons[label("Done")].firstMatch) { app.swipeDown() }
                    pause(1.5)
                } else {
                    XCTFail("Self-accountability must offer its list")
                }
                goBack()
            }
            goBack()
        }
        scrollToTop()
        if seek("quick-tool-checklist") {
            shot("my-day")
            goBack()
        }

        // An account that is offered the full app: the switch at the end of
        // Settings, off; then on, and the Halqah tab is back.
        app.terminate()
        app.launchArguments.append("--uitesting-full-app-offered")
        app.launch()
        guard app.tabBars.buttons.firstMatch.waitForExistence(timeout: 180) else {
            shot("no-tab-bar-offered")
            XCTFail("The app did not reach its navigation tabs")
            return
        }
        pause(6)
        closePopup()
        selectTab(4)
        pause(3)
        let fullApp = app.switches["full-app-switch"]
        for _ in 0..<10 where !(fullApp.exists && fullApp.isHittable) {
            app.swipeUp()
            pause(0.5)
        }
        guard fullApp.exists, fullApp.isHittable else {
            shot("no-full-app-switch")
            XCTFail("An account that is offered the full app must find the switch in Settings")
            return
        }
        shot("offered-switch-off")
        XCTAssertEqual(fullApp.value as? String, "0", "The switch starts off")
        // The switch itself is at the row's trailing edge.
        fullApp.coordinate(withNormalizedOffset: CGVector(dx: language == "ur" ? 0.08 : 0.92, dy: 0.5)).tap()
        pause(2)
        if fullApp.value as? String != "1" {
            fullApp.tap()
            pause(2)
        }
        XCTAssertEqual(fullApp.value as? String, "1", "The switch must turn the full app on")
        // My Halqahs is back above Settings, so the page has grown: bring the
        // switch into view again.
        for _ in 0..<10 where !(fullApp.exists && fullApp.isHittable) {
            app.swipeUp()
            pause(0.5)
        }
        shot("offered-switch-on")
        scrollToTop()
        pause(2)
        shot("full-app-halqah")
        scrollShots("full-app-halqah", count: 1)
    }

    // MARK: - My Day

    /// DI_SCREENSHOTS=myday: My Day as redesigned. The strip of days at the
    /// top and the day's head with its ring; Self-accountability's cards, one
    /// marked by hand beside those the app marked, and what they mean behind
    /// the info button; the last 7 and 30 days counted; Istighfar's card
    /// opening its Tasbih counter, its number set and reached, and the
    /// practice marked by it; the five daily prayers' card opening the
    /// tracker; today's fast chosen on the card; the prayer beads,
    /// the week and the streak; a past day chosen in the strip and changed by
    /// hand (a practice, a prayer, a fast), then the way back to today; the
    /// strip scrolled back; Self-accountability's own page (yesterday, its
    /// last 7 and 30 days, its list, a day older than the 90 days shown and
    /// not changed); the
    /// tracker's year, with several days marked together and that batch
    /// undone; and the Fasting record, with a month holding days older than
    /// the 90. The app starts with a sample of a person's days
    /// (`--uitesting-my-day-sample`). The tour leaves the record as it found
    /// it, apart from three practices' marks (one made by hand, one taken
    /// off, Istighfar marked by its counter), Istighfar's counter (its number
    /// three) and today's fast. It never swipes down on a full page opened from a
    /// card: at its top such a page follows the finger back to its card.
    private func myDayTour() {
        guard openMyDay() else { return }
        pause(2.5)
        shot("my-day")
        XCTAssertTrue(onScreen(app.buttons["my-day-strip-day-0"]), "The strip opens on today, at its end")
        XCTAssertFalse(app.buttons["my-day-strip-today"].exists, "On today there is no way back to it")

        // The sample day's Personal Zikr and Tilawat were marked by the app;
        // beside them, one mark by hand.
        let tahajjud = app.buttons["practice-tahajjud"]
        if bring(tahajjud), !tahajjud.isSelected {
            tahajjud.tap()
            pause(1)
        }
        XCTAssertTrue(tahajjud.isSelected, "A tap marks a practice")
        let personal = app.buttons["practice-personal-zikr"]
        XCTAssertTrue(
            personal.waitForExistence(timeout: 3) && personal.isSelected,
            "What the app saw done is marked like any other"
        )

        // A practice not yet done offers the way to where it is done.
        let online = app.buttons["practice-online-zikr"]
        if online.exists, online.isHittable, online.isSelected {
            online.tap()
            pause(1)
        }
        XCTAssertTrue(
            app.buttons["practice-open-online-zikr"].waitForExistence(timeout: 3),
            "A practice done in the app offers the way there"
        )
        shot("my-day-practices")

        // What the practices mean, behind the card's info button (in the
        // card's head, which the tiles above may have scrolled away).
        scrollToTop()
        let practiceInfo = app.buttons["my-day-practice-info"]
        if bring(practiceInfo, swipes: 3), tap(practiceInfo) {
            pause(1.5)
            shot("my-day-practice-info")
            if !tap(app.buttons["practice-info-done"]) { app.swipeDown() }
            pause(1.2)
        } else {
            XCTFail("Self-accountability must say what it means behind its info button")
        }

        // The last 7 and 30 days of the list, counted (the person's own
        // practice among them), and back to the day's cards.
        scrollToTop()
        let lastWeek = app.buttons["practice-span-7"]
        if bring(lastWeek, swipes: 3) {
            lastWeek.tap()
            pause(1.8)
            shot("my-day-summary-7")
            if tap(app.buttons["practice-span-30"]) {
                pause(1.8)
                shot("my-day-summary-30")
                scrollShots("my-day-summary-30", count: 1)
            } else {
                XCTFail("Self-accountability must count the last 30 days")
            }
            scrollToTop()
            let dayCards = app.buttons["practice-span-day"]
            if bring(dayCards, swipes: 3) {
                dayCards.tap()
                pause(1.2)
            }
            XCTAssertTrue(app.buttons["practice-tahajjud"].waitForExistence(timeout: 3), "The day's cards come back")
        } else {
            XCTFail("Self-accountability must count the last 7 days")
        }

        // Istighfar opens its own Tasbih counter. The first time its number
        // is asked for at once (later from the counter's Edit); it is set to
        // three here, and reaching it marks the practice for the day.
        scrollToTop()
        let istighfar = app.buttons["practice-open-istighfar"]
        if bring(istighfar) {
            istighfar.tap()
            pause(2)
            let number = app.textFields["tasbih-editor-target"]
            if !number.waitForExistence(timeout: 3) {
                _ = tap(app.buttons["tasbih-counter-edit"])
            }
            if number.waitForExistence(timeout: 4) {
                pause(1)
                shot("my-day-counter-number")
                number.tap()
                number.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "3")
                pause(0.6)
                if tap(app.buttons["tasbih-editor-save"]) { pause(1.8) }
            } else {
                XCTFail("Istighfar's counter must let its number be set")
            }
            let count = app.buttons["tasbih-count"]
            if count.waitForExistence(timeout: 4) {
                shot("my-day-counter")
                var taps = 0
                while (Int(count.value as? String ?? "") ?? 3) < 3 && taps < 5 {
                    count.tap()
                    taps += 1
                    pause(0.5)
                }
                pause(1.5)
                shot("my-day-counter-reached")
            } else {
                XCTFail("Istighfar must open the Tasbih counter")
            }
            goBack()
            pause(1.5)
            let marked = app.buttons["practice-istighfar"]
            XCTAssertTrue(
                marked.waitForExistence(timeout: 3) && marked.isSelected,
                "Reaching the counter's number marks Istighfar"
            )
            if bring(marked) { shot("my-day-counter-marked") }
        } else {
            XCTFail("Istighfar's card must lead to its Tasbih counter")
        }

        // The five daily prayers open the prayer tracker.
        scrollToTop()
        let fivePrayers = app.buttons["practice-open-congregation"]
        if bring(fivePrayers) {
            fivePrayers.tap()
            pause(2)
            XCTAssertTrue(
                app.buttons["prayer-year-previous"].waitForExistence(timeout: 4),
                "The five daily prayers open the prayer tracker"
            )
            shot("my-day-five-prayers-tracker")
            goBack()
        } else {
            XCTFail("The five daily prayers' card must lead to the prayer tracker")
        }

        // Today's fast, chosen on the card itself.
        scrollToTop()
        if tap(app.buttons["my-day-ring-fast"]) {
            pause(1.5)
            let fast = app.buttons["my-day-fast-voluntary"]
            if fast.waitForExistence(timeout: 3), fast.isHittable, !fast.isSelected {
                fast.tap()
                pause(1.2)
            }
            XCTAssertTrue(app.buttons["my-day-fast-voluntary"].isSelected, "A tap records the day's fast")
            shot("my-day-fasting-card")
        } else {
            XCTFail("My Day's head must lead to the Fasting record")
        }

        // The page from top to bottom.
        scrollToTop()
        pause(1.5)
        shot("my-day-top")
        scrollShots("my-day", count: 4)

        // The prayer beads, the week and the streak; what the marks mean.
        scrollToTop()
        if tap(app.buttons["my-day-ring-prayers"]) {
            pause(1.5)
            shot("my-day-prayers")
            if tap(app.buttons["my-day-prayer-info"]) {
                pause(1.5)
                shot("my-day-prayer-info")
                if !tap(app.buttons["prayer-info-done"]) { app.swipeDown() }
                pause(1.2)
            } else {
                XCTFail("The prayer card must say what its marks mean behind its info button")
            }
        } else {
            XCTFail("My Day's head must lead to the prayer tracker")
        }

        // A past day, chosen in the strip: everything under it follows.
        scrollToTop()
        let pastDay = app.buttons["my-day-strip-day-3"]
        if onScreen(pastDay), tap(pastDay) {
            pause(1.8)
            shot("my-day-past-day")
            XCTAssertTrue(app.buttons["my-day-strip-today"].waitForExistence(timeout: 3), "A past day offers the way back to today")

            // One of its practices not yet marked, marked by hand, and the
            // mark taken off again.
            let practice = ["practice-istighfar", "practice-durood", "practice-congregation"]
                .map { app.buttons[$0] }
                .first { $0.exists && !$0.isSelected } ?? app.buttons["practice-durood"]
            if bring(practice) {
                let was = practice.isSelected
                practice.tap()
                pause(1.2)
                XCTAssertNotEqual(practice.isSelected, was, "A past day's practice is changed by hand")
                shot("my-day-past-day-marked")
                practice.tap()
                pause(1)
            } else {
                XCTFail("A past day shows its practices")
            }

            // One of its prayers moved on through the four marks and round
            // to where it was.
            scrollToTop()
            if tap(app.buttons["my-day-ring-prayers"]) {
                pause(1.5)
                let isha = app.buttons["my-day-prayer-isha"]
                if isha.exists, isha.isHittable {
                    isha.tap()
                    pause(1.5)
                    shot("my-day-past-day-prayers")
                    for _ in 0..<3 {
                        isha.tap()
                        pause(0.8)
                    }
                } else {
                    XCTFail("A past day's prayers can be marked")
                }
            }

            // Its fast, recorded and cleared.
            scrollToTop()
            if tap(app.buttons["my-day-ring-fast"]) {
                pause(1.5)
                let qada = app.buttons["my-day-fast-qada"]
                let before = ["none", "ramadan", "qada", "voluntary"].first { app.buttons["my-day-fast-" + $0].isSelected }
                if qada.exists, qada.isHittable {
                    qada.tap()
                    pause(1.2)
                    XCTAssertTrue(qada.isSelected, "A past day's fast is recorded by hand")
                    shot("my-day-past-day-fast")
                    if let before { _ = tap(app.buttons["my-day-fast-" + before]) }
                    pause(1)
                } else {
                    XCTFail("A past day's fast can be recorded")
                }
            }

            scrollToTop()
            if tap(app.buttons["my-day-strip-today"]) {
                pause(1.8)
                XCTAssertFalse(app.buttons["my-day-strip-today"].exists, "Back on today")
                shot("my-day-back-to-today")
            } else {
                XCTFail("The way back to today must be offered")
            }
        } else {
            XCTFail("My Day's strip must offer the days before today")
        }

        // The strip scrolled back towards its oldest day.
        scrollToTop()
        let strip = app.descendants(matching: .any)["my-day-strip"].firstMatch
        if strip.exists {
            let far = app.buttons["my-day-strip-day-40"]
            var swipes = 0
            while !(onScreen(far) && far.isHittable) && swipes < 12 {
                // Older days lie before today: to the left in English,
                // to the right in Urdu.
                if language == "ur" {
                    strip.swipeLeft(velocity: .slow)
                } else {
                    strip.swipeRight(velocity: .slow)
                }
                swipes += 1
                pause(0.6)
            }
            pause(0.8)
            shot("my-day-strip-back")
            if onScreen(far), far.isHittable {
                far.tap()
                pause(1.8)
                shot("my-day-strip-far-day")
                XCTAssertTrue(app.buttons["my-day-strip-today"].exists, "Forty days back offers the way to today")
                if tap(app.buttons["my-day-strip-today"]) { pause(1.5) }
            } else {
                XCTFail("The strip must reach forty days back")
            }
        } else {
            XCTFail("My Day must show its strip of days")
        }

        // Self-accountability's own page: the day, the month, the list.
        scrollToTop()
        if reach("my-day-self-accountability") {
            shot("self-accountability")
            // Yesterday's five prayers were all marked in congregation on the
            // tracker, so the app marked that practice by itself. Yesterday
            // is in this week's row, or else in the month.
            var yesterday = tap(app.buttons["self-accountability-day-1"])
            if !yesterday {
                let cell = app.buttons["self-accountability-cell-" + dayKey(back: 1)]
                if !cell.exists { _ = tap(app.buttons["self-accountability-previous"]) }
                if bring(cell) {
                    cell.tap()
                    yesterday = true
                }
            }
            if yesterday {
                pause(1.2)
                XCTAssertTrue(
                    app.buttons["practice-congregation"].isSelected,
                    "All five prayers marked on the tracker mark the practice"
                )
                shot("self-accountability-yesterday")
            } else {
                XCTFail("Self-accountability must show yesterday")
            }
            // The last 7 and 30 days, on the page as well.
            let pageWeek = app.buttons["self-accountability-span-7"]
            if bring(pageWeek) {
                pause(1)
                shot("self-accountability-summary-7")
                if tap(app.buttons["self-accountability-span-30"]) {
                    pause(1.8)
                    shot("self-accountability-summary-30")
                } else {
                    XCTFail("Self-accountability's page must count the last 30 days")
                }
            } else {
                XCTFail("Self-accountability's page must count the last days")
            }
            if tap(app.buttons["self-accountability-edit"]) {
                pause(2)
                shot("self-accountability-list")
                if !tap(app.buttons[label("Done")].firstMatch) { app.swipeDown() }
                pause(1.5)
            } else {
                XCTFail("Self-accountability must offer its list")
            }
            // A day older than the 90: shown as it stands, not changed.
            let previous = app.buttons["self-accountability-previous"]
            if bring(previous) {
                for _ in 0..<monthsBack(95) {
                    previous.tap()
                    pause(0.8)
                }
                let old = app.buttons["self-accountability-cell-" + dayKey(back: 95)]
                if bring(old) {
                    old.tap()
                    pause(1.5)
                    XCTAssertTrue(
                        app.descendants(matching: .any)["my-day-locked-note"].waitForExistence(timeout: 3),
                        "A day older than the 90 says it cannot be changed"
                    )
                    XCTAssertFalse(app.buttons["practice-tahajjud"].isEnabled, "An older day's practices are not changed")
                    shot("self-accountability-locked-day")
                } else {
                    XCTFail("The month must show a day older than the 90")
                }
            }
            goBack()
        } else {
            XCTFail("My Day must open Self-accountability's own page")
        }

        // The prayer tracker a year back, and several days marked together.
        scrollToTop()
        if tap(app.buttons["my-day-ring-prayers"]), tap(app.buttons["my-day-prayer-year"]) {
            pause(2)
            shot("prayer-year")
            if tap(app.buttons["prayer-year-previous"]) {
                pause(1.5)
                shot("prayer-year-month-before")
                _ = tap(app.buttons["prayer-year-next"])
                pause(1.5)
            }
            if tap(app.buttons["prayer-year-mark-several"]) || tap(app.buttons["prayer-year-select"]) {
                pause(1)
                var chosen = 0
                for back in [2, 3, 5] {
                    let cell = app.buttons["prayer-year-day-" + dayKey(back: back)]
                    if cell.exists, cell.isHittable {
                        cell.tap()
                        chosen += 1
                    }
                }
                // In a month's first days those lie in the month before.
                if chosen == 0 { _ = tap(app.buttons["prayer-year-whole-month"]) }
                pause(1)
                shot("prayer-year-choosing")
                if tap(app.buttons["prayer-year-choose-mark"]) {
                    pause(1.5)
                    _ = tap(app.buttons["prayer-batch-mark-jamaat"])
                    pause(0.8)
                    shot("prayer-batch")
                    if tap(app.buttons["prayer-batch-set"]) {
                        pause(2)
                        XCTAssertTrue(app.staticTexts["prayer-year-notice"].waitForExistence(timeout: 5), "A batch must say what it changed")
                        shot("prayer-year-marked")
                        if tap(app.buttons["prayer-year-undo"]) {
                            pause(2)
                            shot("prayer-year-undone")
                        } else {
                            XCTFail("A batch must offer its undo")
                        }
                    } else {
                        XCTFail("The marks are saved by the sheet's own button")
                    }
                } else {
                    XCTFail("Days chosen must lead to the choice of the mark")
                }
            } else {
                XCTFail("The year's tracker must offer several days at once")
            }
            goBack()
        } else {
            XCTFail("My Day must open the prayer tracker's year")
        }

        // The Fasting record's own page, and a month holding days older than
        // the 90: shown, and not changed.
        scrollToTop()
        if tap(app.buttons["my-day-ring-fast"]), tap(app.buttons["my-day-fasting"]) {
            pause(2)
            shot("fasting")
            let previous = app.buttons["fasting-previous"]
            if bring(previous) {
                for _ in 0..<monthsBack(95) {
                    previous.tap()
                    pause(0.8)
                }
                pause(1)
                XCTAssertTrue(
                    app.descendants(matching: .any)["my-day-locked-note"].waitForExistence(timeout: 3),
                    "A month with days older than the 90 says so"
                )
                shot("fasting-older-month")
                let old = app.buttons["fasting-day-" + dayKey(back: 95)]
                if bring(old) {
                    old.tap()
                    pause(1.2)
                    shot("fasting-locked-day")
                    _ = tap(app.alerts.buttons.firstMatch)
                    pause(1)
                }
            }
            goBack()
        } else {
            XCTFail("My Day must open the Fasting record")
        }
    }

    /// My Day, from wherever this build keeps it: Today's tools, All tools,
    /// or the More tab.
    private func openMyDay() -> Bool {
        selectTab(0)
        scrollToTop()
        if reach("quick-tool-checklist", swipes: 4) { return true }
        scrollToTop()
        if reach("quick-tool-square.grid.2x2", swipes: 4), reach("tool-checklist", swipes: 4) { return true }
        selectTab(4)
        scrollToTop()
        if reach("more-my-day", swipes: 6) { return true }
        shot("no-my-day")
        XCTFail("My Day must be one tap from Today, the tools or More")
        return false
    }

    /// Scrolls until the button can be tapped, and taps it. It does not fail
    /// when the button never turns up: the caller says what that means.
    private func reach(_ identifier: String, swipes: Int = 8) -> Bool {
        let element = app.buttons[identifier]
        guard bring(element, swipes: swipes) else { return false }
        element.tap()
        pause(2)
        return true
    }

    /// Scrolls until the element can be tapped; false when it never can.
    private func bring(_ element: XCUIElement, swipes: Int = 8) -> Bool {
        for _ in 0..<swipes {
            if element.exists && element.isHittable { return true }
            app.swipeUp()
            pause(0.5)
        }
        return element.exists && element.isHittable
    }

    /// Whether the element's middle is on the screen. Asked of a day far
    /// along My Day's strip, `isHittable` fails instead of saying no.
    private func onScreen(_ element: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        guard !frame.isEmpty else { return false }
        return app.windows.firstMatch.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    /// The key a day is kept under ("yyyy-MM-dd"), so many days before today.
    private func dayKey(back: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let day = calendar.date(byAdding: .day, value: -back, to: Date()) ?? Date()
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// How many months back from this one lies the day so many days before
    /// today: the pages a month's calendar turns back to show it.
    private func monthsBack(_ back: Int) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = Date()
        let day = calendar.date(byAdding: .day, value: -back, to: now) ?? now
        let here = calendar.dateComponents([.year, .month], from: now)
        let there = calendar.dateComponents([.year, .month], from: day)
        return ((here.year ?? 0) - (there.year ?? 0)) * 12 + (here.month ?? 0) - (there.month ?? 0)
    }

    @discardableResult
    private func seek(_ identifier: String) -> Bool {
        for _ in 0..<8 {
            let element = app.buttons[identifier]
            if element.exists && element.isHittable {
                element.tap()
                pause(2)
                return true
            }
            app.swipeUp()
            pause(0.5)
        }
        XCTFail("Missing audit destination: \(identifier)")
        shot("missing-" + identifier)
        return false
    }

    private func scrollToTop() {
        for _ in 0..<4 { app.swipeDown() }
        pause(1)
    }

    /// The tabs in their order: Today, Read, Zikr, Discover, then More
    /// (Halqah in the full app).
    private func selectTab(_ index: Int) {
        let tab = app.tabBars.buttons.element(boundBy: index)
        if tab.exists { tab.tap() }
        pause(1)
    }

    private func label(_ key: String) -> String {
        Self.labels[language]?[key] ?? key
    }

    private func button(_ key: String) -> XCUIElement {
        onScreen(app.buttons.matching(NSPredicate(format: "label == %@", label(key))))
    }

    /// The first of the matches that can be tapped: Read keeps each reader it
    /// has opened, hidden, with its own copy of the switch.
    private func onScreen(_ matches: XCUIElementQuery) -> XCUIElement {
        _ = matches.firstMatch.waitForExistence(timeout: 6)
        for index in 0..<matches.count {
            let element = matches.element(boundBy: index)
            if element.isHittable { return element }
        }
        return matches.firstMatch
    }

    /// Taps it if it turns up; false when it never did.
    private func tap(_ element: XCUIElement) -> Bool {
        guard element.waitForExistence(timeout: 6), element.isHittable else { return false }
        element.tap()
        return true
    }

    /// The shelf's first card, by where it sits (the cards are not exposed as
    /// list cells).
    private func tapFirstCard() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.22)).tap()
    }

    private func goBack() {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.exists, back.isHittable {
            back.tap()
        } else {
            app.swipeRight()
        }
        pause(1.5)
    }

    /// The day's picture opens over Today on launch when one is published.
    private func closePopup() {
        let done = app.buttons[label("Done")].firstMatch
        if done.waitForExistence(timeout: 3) {
            shot("daily-picture")
            done.tap()
            pause(1.5)
        }
    }

    private func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }
}
