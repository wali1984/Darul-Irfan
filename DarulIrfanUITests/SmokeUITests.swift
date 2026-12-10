import XCTest

/// Launch smoke tests.
///
/// Assumptions (verified against the app source):
/// DEBUG-only launch arguments provide deterministic onboarding and completed
/// states without requesting simulator location or notification permissions.
final class SmokeUITests: XCTestCase {

    /// Exactly five, and no more: iPhone folds anything past the fifth into a
    /// system "More" list, which is how a tab once stopped being a tab button
    /// when Hadith was briefly given a sixth tab. Quran and Hadith now sit
    /// together under Read. Must match RootView's tab labels (v1.11 renamed
    /// Explore to Discover and More to Community). The fifth is the app's own
    /// More tab for everyone (Phase 1) and Halqah in the full app, which only
    /// the accounts the Silsila's admins chose can switch to (AppPhase).
    private let tabLabels = ["Today", "Read", "Zikr", "Discover", "More"]
    private let fullAppTabLabels = ["Today", "Read", "Zikr", "Discover", "Halqah"]

    override func setUp() {
        continueAfterFailure = false
    }

    /// The assertions match English UI strings; pin the app run to English so
    /// the suite passes on simulators whose language is Urdu.
    ///
    /// A test run shows Phase 1, as everyone sees the app, whatever the
    /// simulator's last run left behind. `phase` asks for the full app
    /// ("--uitesting-full-app"), for an account that is offered it with the
    /// switch still off ("--uitesting-full-app-offered"), or for an account
    /// that runs Halqahs, signed in on the Admin sign-in page
    /// ("--uitesting-halqah-admin").
    private func makeApp(completedOnboarding: Bool = true, phase: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchArguments.append(completedOnboarding ? "--uitesting-complete-onboarding" : "--uitesting-reset-onboarding")
        if let phase { app.launchArguments.append(phase) }
        return app
    }

    // MARK: - Launch

    /// A fresh install must show the contextual onboarding welcome screen.
    func testFreshLaunchShowsOnboarding() {
        let app = makeApp(completedOnboarding: false)
        app.launch()
        let getStarted = app.buttons["Get Started"]
        XCTAssertTrue(getStarted.waitForExistence(timeout: 20), "Expected onboarding on a fresh launch")
    }

    // MARK: - Tab bar

    func testTodayOpensLocalMoonSightingCorrection() {
        let app = makeApp()
        app.launch()
        // The tab is kept across launches (root.selectedTab) and the shared
        // simulator may have been left on another, and an announcement can
        // stand over the page: choose Today first, as the other tests choose
        // theirs.
        openTab("Today", in: app)
        let date = app.buttons["today.hijri-correction"]
        XCTAssertTrue(date.waitForExistence(timeout: 60))
        date.tap()
        XCTAssertTrue(app.navigationBars["Local moon sighting"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Calculated Hijri date"].exists)
        XCTAssertTrue(app.staticTexts["Your local date"].exists)
        // Date correction uses the shared raised adjustment buttons, not a
        // system Stepper. Exercise their behavior as well as their presence.
        let decrease = app.buttons["- Date correction"]
        let increase = app.buttons["+ Date correction"]
        let reset = app.buttons["Use calculated date"]
        XCTAssertTrue(decrease.waitForExistence(timeout: 5))
        XCTAssertTrue(increase.exists)
        XCTAssertTrue(reset.exists)
        XCTAssertGreaterThanOrEqual(decrease.frame.height, 48)
        XCTAssertGreaterThanOrEqual(increase.frame.height, 48)
        func waitEnabled(_ element: XCUIElement, _ enabled: Bool) {
            let expectation = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "enabled == %@", NSNumber(value: enabled)), object: element
            )
            XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed)
        }
        if reset.isEnabled { reset.tap() }
        waitEnabled(reset, false)
        increase.tap()
        waitEnabled(reset, true)
        decrease.tap()
        waitEnabled(reset, false)
        increase.tap()
        waitEnabled(reset, true)
        increase.tap()
        waitEnabled(increase, false)
        reset.tap()
        waitEnabled(reset, false)
        waitEnabled(increase, true)
    }

    func testPersonalZikrOpensFromZikrAndKeepsShajraInTheSamePage() {
        let app = makeApp()
        app.launch()
        let zikr = app.tabBars.buttons["Zikr"]
        XCTAssertTrue(zikr.waitForExistence(timeout: 60))
        // A published first-launch announcement can cover the tab bar after
        // its accessibility elements already exist. Exercise its actual Done
        // button; do not tap the obscured tab or suppress production content.
        let tabReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: zikr)
        if XCTWaiter.wait(for: [tabReady], timeout: 3) != .completed {
            let announcement = app.navigationBars["Announcement"]
            if announcement.waitForExistence(timeout: 15) {
                let done = announcement.buttons["Done"]
                XCTAssertTrue(done.waitForExistence(timeout: 5))
                done.tap()
            }
        }
        let visibleTab = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: zikr)
        XCTAssertEqual(XCTWaiter.wait(for: [visibleTab], timeout: 15), .completed)
        zikr.tap()
        let personal = app.buttons["personal-zikr-entry"]
        XCTAssertTrue(personal.waitForExistence(timeout: 10))
        // The official Halqa and schedule now precede this entry. Wait for
        // the tab transition, then reach it through the real scroll view.
        let content = app.scrollViews.firstMatch
        XCTAssertTrue(content.waitForExistence(timeout: 10))
        for _ in 0..<10 where !personal.isHittable { content.swipeUp() }
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"), object: personal
        )
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        personal.tap()
        XCTAssertTrue(app.staticTexts["1st Latifa"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Start"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Your Daily Personal Zikr"
        attachment.lifetime = .keepAlways
        add(attachment)
        let shajra = app.buttons["Read Shajra"]
        for _ in 0..<3 where !shajra.isHittable { app.swipeUp() }
        XCTAssertTrue(shajra.exists)
        shajra.tap()
        XCTAssertTrue(app.buttons["Close Shajra"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Your Daily Personal Zikr"].exists)
    }

    /// Self-accountability (Muhasba), in the Chain of Transmission's look,
    /// follows it and opens My Day in the Zikr tab.
    /// My Day's Online Zikr card, on a day without its mark, brings the tab
    /// back to its own top; a day already marked is left as it was found.
    func testMuhasbaOpensMyDayFromZikr() {
        let app = makeApp()
        app.launch()
        openTab("Zikr", in: app)
        let muhasba = app.buttons["muhasba-entry"]
        reveal(muhasba, in: app)
        XCTAssertTrue(muhasba.label.contains("Self-accountability (Muhasba)"), "The card is named Self-accountability (Muhasba), not \(muhasba.label)")
        let shajra = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Chain of Transmission")).firstMatch
        XCTAssertTrue(shajra.exists, "The Zikr tab keeps the Chain of Transmission")
        XCTAssertGreaterThan(muhasba.frame.minY, shajra.frame.minY, "Self-accountability follows the Chain of Transmission")
        muhasba.tap()
        XCTAssertTrue(app.navigationBars["My Day"].waitForExistence(timeout: 10), "The card opens My Day")

        let online = app.buttons["practice-open-online-zikr"]
        if online.waitForExistence(timeout: 5) {
            reveal(online, in: app)
            online.tap()
            XCTAssertTrue(muhasba.waitForExistence(timeout: 10), "Online Zikr brings the Zikr tab back to its top")
            XCTAssertFalse(app.navigationBars["My Day"].exists, "My Day leaves the Zikr tab's stack")
        } else {
            XCTAssertTrue(app.buttons["practice-online-zikr"].exists, "My Day lists Online Zikr")
        }
    }

    /// Verifies all five tabs exist and are tappable. If the install is fresh
    /// it first walks onboarding defensively; when onboarding cannot be
    /// completed in this environment (no location/network), the test skips.
    func testTabBarButtonsExistAndSwitchTabs() {
        let app = makeApp()
        app.launch()

        let prayerTab = app.tabBars.buttons["Today"]
        XCTAssertTrue(prayerTab.waitForExistence(timeout: 20), "Expected the completed five-tab shell")

        assertAllTabsExist(in: app)

        // No system-generated overflow tab: its presence would mean a real tab
        // had been pushed off the bar.
        XCTAssertEqual(app.tabBars.buttons.count, tabLabels.count,
                       "Expected exactly \(tabLabels.count) tabs with no iOS overflow tab")

        for label in tabLabels {
            let button = app.tabBars.buttons[label]
            button.tap()
            XCTAssertTrue(button.isSelected, "Tapping the \(label) tab should select it")
        }
    }

    /// Read must offer its three readers as equals in one switch: Hadith and
    /// the books cannot be buried inside the Quran, nor reachable only
    /// through it.
    func testReadTabOffersQuranHadithAndBooksAsEqualDestinations() {
        let app = makeApp()
        app.launch()

        let readTab = app.tabBars.buttons["Read"]
        XCTAssertTrue(readTab.waitForExistence(timeout: 20), "Expected a Read tab")
        readTab.tap()

        // Launching with a --uitesting argument clears the remembered reader,
        // so Read opens on the Quran, with the switch at the top of its page.
        let hadith = app.buttons["Hadith"]
        XCTAssertTrue(app.buttons["Quran"].waitForExistence(timeout: 10), "Read must offer Quran")
        XCTAssertTrue(hadith.waitForExistence(timeout: 10), "Read must offer Hadith")
        XCTAssertTrue(app.buttons["Books"].waitForExistence(timeout: 10), "Read must offer Books")
        XCTAssertTrue(app.buttons["read.saved"].waitForExistence(timeout: 10), "Read must offer Saved")

        // Choosing one must not hide the others: the switch keeps all three
        // one tap away.
        hadith.tap()
        XCTAssertTrue(
            app.buttons["Quran"].waitForExistence(timeout: 10),
            "Choosing a reader should keep the Quran one tap away"
        )
        XCTAssertTrue(
            app.buttons["Books"].waitForExistence(timeout: 10),
            "Choosing a reader should keep the books one tap away"
        )
    }

    // MARK: - Phase 1 and the full app

    /// The full app is the app as it was before Phase 1: the same five tabs,
    /// the fifth named Halqah.
    func testTheFullAppKeepsItsHalqahTab() {
        let app = makeApp(phase: "--uitesting-full-app")
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 20), "Expected the completed five-tab shell")
        assertAllTabsExist(in: app, labels: fullAppTabLabels)
        XCTAssertEqual(app.tabBars.buttons.count, fullAppTabLabels.count)
        XCTAssertFalse(app.tabBars.buttons["More"].exists, "The full app names its fifth tab Halqah")
    }

    /// Phase 1 keeps the person's own practice one tap from Today. More
    /// listed it until December 2026; All tools holds the four pages
    /// (Self-accountability, My Day, Private notes and the Fasting record).
    /// Self-accountability: one tap marks a practice and a second takes the
    /// mark off, with nothing to fill in or send.
    func testAllToolsOpensSelfAccountabilityInPhaseOne() {
        let app = makeApp()
        app.launch()
        openTab("More", in: app)
        XCTAssertFalse(app.tabBars.buttons["Halqah"].exists, "Phase 1 has no Halqah tab")
        XCTAssertTrue(app.buttons["settings-about"].waitForExistence(timeout: 10), "More is the settings, About Darul Irfan App first")
        XCTAssertFalse(app.buttons["more-self-accountability"].exists, "The practice group left More")
        XCTAssertFalse(app.buttons["silsila-teachings"].exists, "The Silsila's pages left More for Discover")

        openTab("Today", in: app)
        openAllTools(in: app)
        assertThePracticeTools(in: app)
        let entry = app.buttons["tool-checkmark.seal"]
        reveal(entry, in: app)
        entry.tap()

        let practice = app.buttons["practice-tahajjud"]
        XCTAssertTrue(practice.waitForExistence(timeout: 10), "The form's practices must be listed")
        XCTAssertTrue(app.buttons["practice-online-zikr"].exists)
        reveal(practice, in: app)
        // The marks are this simulator's own file: the day is left as it was found.
        let wasMarked = practice.isSelected
        practice.tap()
        waitSelected(practice, !wasMarked)
        practice.tap()
        waitSelected(practice, wasMarked)
    }

    /// The full app keeps the four pages in All tools as well, and its Halqah
    /// tab let go of the same two groups.
    func testTheFullAppKeepsThePracticePagesInAllTools() {
        let app = makeApp(phase: "--uitesting-full-app")
        app.launch()
        openTab("Halqah", in: app)
        XCTAssertTrue(app.buttons["settings-about"].waitForExistence(timeout: 10), "Settings opens with About Darul Irfan App")
        XCTAssertFalse(app.buttons["more-self-accountability"].exists, "The practice group is not on the Halqah tab")
        XCTAssertFalse(app.buttons["silsila-teachings"].exists, "The Silsila's pages left the Halqah tab for Discover")

        openTab("Today", in: app)
        openAllTools(in: app)
        assertThePracticeTools(in: app)
    }

    /// The way in for the Silsila's admins is kept: About Darul Irfan App,
    /// the first row of Settings, then Admin sign-in. Nobody is shown the
    /// switch to the full app until their account is offered it.
    func testAdminSignInIsReachedFromAboutDarulIrfanApp() {
        let app = makeApp()
        app.launch()
        openTab("More", in: app)
        let about = app.buttons["settings-about"]
        reveal(about, in: app)
        XCTAssertFalse(app.buttons["full-halqah-section"].exists, "Only an admin of the Halqah section is shown the Full Halqah section")
        XCTAssertTrue(about.label.contains("About Darul Irfan App"), "The row is named About Darul Irfan App, not \(about.label)")
        XCTAssertLessThan(about.frame.minY, app.buttons["settings-location"].frame.minY,
                          "About Darul Irfan App is the first row of Settings")
        about.tap()
        let admin = app.buttons["about-admin-sign-in"]
        reveal(admin, in: app)
        admin.tap()
        XCTAssertTrue(app.navigationBars["Admin sign-in"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.switches["full-app-switch"].exists, "The switch is shown only to an account that is offered the full app")
    }

    /// An account that is offered the full app finds the switch at the end of
    /// Settings, off. On brings the Halqah tab back; off returns to More.
    /// Since Name joined Settings, the switch can open behind the floating
    /// tab bar, where it still counts as hittable and a tap reaches the tab
    /// bar instead: each flip first brings it clear of the tab bar.
    func testTheSwitchTurnsTheFullAppOnAndOff() {
        let app = makeApp(phase: "--uitesting-full-app-offered")
        app.launch()
        openTab("More", in: app)
        let fullApp = app.switches["full-app-switch"]
        bringIntoView(fullApp, in: app)
        XCTAssertEqual(fullApp.value as? String, "0", "The switch starts off: Phase 1 until it is turned on")

        flip(fullApp, to: "1")
        XCTAssertTrue(app.tabBars.buttons["Halqah"].waitForExistence(timeout: 10), "On must bring the Halqah tab back")
        XCTAssertFalse(app.tabBars.buttons["More"].exists)
        XCTAssertEqual(app.tabBars.buttons.count, fullAppTabLabels.count)

        bringIntoView(fullApp, in: app)
        flip(fullApp, to: "0")
        XCTAssertTrue(app.tabBars.buttons["More"].waitForExistence(timeout: 10), "Off must return to Phase 1")
        XCTAssertFalse(app.tabBars.buttons["Halqah"].exists)
    }

    /// An admin of the Halqah section ("--uitesting-halqah-admin": an account
    /// that runs Halqahs, signed in on the Admin sign-in page by
    /// `HalqahAdminFixture`) finds no Full Halqah section on More (owner,
    /// 9 December 2026, 21:05). It is under "Signed in as" on the Admin
    /// sign-in page, reached from About Darul Irfan App, and opens the Halqah
    /// section on a page of its own. The full app, with My Halqahs on its
    /// Halqah tab, never shows it.
    func testAnAdminOpensTheFullHalqahSectionFromAdminSignIn() {
        let app = makeApp(phase: "--uitesting-halqah-admin")
        app.launch()
        openTab("More", in: app)
        let about = app.buttons["settings-about"]
        reveal(about, in: app)
        XCTAssertFalse(app.buttons["full-halqah-section"].exists, "More has no Full Halqah section, for an admin either")
        about.tap()
        let adminSignIn = app.buttons["about-admin-sign-in"]
        reveal(adminSignIn, in: app)
        adminSignIn.tap()
        XCTAssertTrue(app.navigationBars["Admin sign-in"].waitForExistence(timeout: 10))
        let signedIn = app.staticTexts["admin-signed-in"]
        XCTAssertTrue(signedIn.waitForExistence(timeout: 10), "The admin is signed in on this page")
        let section = app.buttons["full-halqah-section"]
        XCTAssertTrue(section.waitForExistence(timeout: 10), "Signed in, an admin finds the Full Halqah section here")
        XCTAssertTrue(section.label.contains("Full Halqah section"), "The button is named Full Halqah section, not \(section.label)")
        XCTAssertLessThan(signedIn.frame.minY, section.frame.minY, "The button comes under Signed in as")
        reveal(section, in: app)
        section.tap()
        XCTAssertTrue(app.navigationBars["Halqah"].waitForExistence(timeout: 10), "The button opens the Halqah section")

        app.terminate()
        app.launchArguments.append("--uitesting-full-app")
        app.launch()
        openTab("Halqah", in: app)
        XCTAssertTrue(app.buttons["settings-about"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["full-halqah-section"].exists, "The full app has My Halqahs in its place")
    }

    // MARK: - Discover and Today (the owner's order of December 2026)

    /// Discover's switch is Silsila, Bayans, Updates, and it opens on Bayans
    /// each time the app is started (owner, 10 December 2026). A section
    /// chosen stays chosen while the app is open, also after another tab.
    /// Silsila shows the centre's card first, then the Silsila's pages, which
    /// left the fifth tab, then the programmes. Events and Topics are no
    /// longer in the switch.
    func testDiscoverOpensOnBayansAndKeepsAChoiceWhileOpen() {
        let app = makeApp()
        app.launch()
        openTab("Discover", in: app)
        let silsila = app.buttons["Silsila"]
        let bayans = app.buttons["Bayans"]
        let updates = app.buttons["Updates"]
        XCTAssertTrue(silsila.waitForExistence(timeout: 10), "Discover must offer Silsila")
        XCTAssertTrue(bayans.exists, "Discover must offer Bayans")
        XCTAssertTrue(updates.exists, "Discover must offer Updates")
        XCTAssertTrue(bayans.isSelected, "Discover opens on Bayans")
        XCTAssertLessThan(silsila.frame.minX, bayans.frame.minX, "Silsila comes before Bayans")
        XCTAssertLessThan(bayans.frame.minX, updates.frame.minX, "Bayans comes before Updates")
        XCTAssertFalse(app.buttons["Events"].exists, "Events was renamed Silsila")
        XCTAssertFalse(app.buttons["Topics"].exists, "The Topics moved to Today")

        // A section chosen stays chosen while the app is open, also after
        // another tab.
        silsila.tap()
        waitSelected(silsila, true)
        openTab("Today", in: app)
        openTab("Discover", in: app)
        waitSelected(silsila, true)
        XCTAssertFalse(bayans.isSelected, "Silsila stays chosen after another tab")

        let centre = app.buttons["discover-centre"]
        let aboutSilsila = app.buttons["silsila-aboutSilsila"]
        XCTAssertTrue(centre.waitForExistence(timeout: 10), "The centre's card must be in Silsila")
        XCTAssertTrue(aboutSilsila.waitForExistence(timeout: 10), "The Silsila's pages must be in Discover")
        XCTAssertLessThan(centre.frame.maxY, aboutSilsila.frame.minY, "The centre's card comes before the Silsila's pages")
        for identifier in [
            "method-of-zikr-shortcut", "silsila-sheikhAbdulQadeerAwan", "silsila-sheikhMuhammadAkramAwan",
            "silsila-shajra", "silsila-teachings",
        ] {
            XCTAssertTrue(app.buttons[identifier].exists, "Missing in Discover > Silsila: \(identifier)")
        }
        XCTAssertFalse(app.buttons["silsila-about-app"].exists, "About Darul Irfan App is a row of Settings")

        // The programmes follow, as the Events section listed them.
        let programmes = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label ==[c] %@", "Regular programmes")).firstMatch
        XCTAssertTrue(programmes.waitForExistence(timeout: 30), "Silsila must still list the programmes")

        let teachings = app.buttons["silsila-teachings"]
        reveal(teachings, in: app)
        teachings.tap()
        XCTAssertTrue(app.navigationBars["Teachings"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["silsila-tasawwuf"].waitForExistence(timeout: 10), "Teachings must list its pages")

        // The next start opens on Bayans again: nothing is kept for it.
        app.terminate()
        app.launch()
        openTab("Discover", in: app)
        XCTAssertTrue(bayans.waitForExistence(timeout: 10), "Discover must offer Bayans after a new start")
        waitSelected(bayans, true)
        XCTAssertFalse(silsila.isSelected, "The section chosen in the run before is not kept")
    }

    /// Today: the tools, My Day first; Today's Light, which names its zikr
    /// card Tasbih, on the switch and in the card's heading; then the Theme
    /// of the day alone, just below Today's Light (owner, 10 December 2026:
    /// "Move Today "Theme of the day" card below Today's light"); no Topics
    /// section.
    func testTodayShowsTheThemeOfTheDayAndTasbihInTodaysLight() {
        let app = makeApp()
        app.launch()
        openTab("Today", in: app)
        let myDay = app.buttons["quick-tool-checklist"]
        let duas = app.buttons["quick-tool-hands.and.sparkles"]
        XCTAssertTrue(myDay.waitForExistence(timeout: 10) && duas.exists, "Today must offer its tools")
        XCTAssertLessThan(myDay.frame.minX, duas.frame.minX, "My Day is the first tool")

        // The Tasbih orb above carries the same name: the switch's choice is
        // the one that is not an orb.
        let tasbih = app.buttons.matching(
            NSPredicate(format: "label == %@ AND NOT (identifier BEGINSWITH %@)", "Tasbih", "quick-tool-")
        ).firstMatch
        bringIntoView(tasbih, in: app)
        tasbih.tap()
        waitSelected(tasbih, true)
        let count = app.buttons["today-zikr-count"]
        XCTAssertTrue(count.waitForExistence(timeout: 10), "Tasbih must show the day's tasbih")
        let heading = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label ==[c] %@", "Tasbih of the Day")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5), "The card's heading must read Tasbih of the Day")
        XCTAssertFalse(
            app.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] %@", "Zikr of the Day")).firstMatch.exists,
            "The card is no longer headed Zikr of the Day"
        )

        // Just below Today's Light: the Theme of the day. The drags start
        // clear of the switch on the way down.
        let theme = app.buttons["today-theme-of-the-day"]
        bringIntoView(theme, in: app, clearOf: tasbih)
        XCTAssertTrue(theme.label.localizedCaseInsensitiveContains("Theme of the day"), "Today must show the theme of the day")
        XCTAssertLessThan(myDay.frame.minY, theme.frame.minY, "The theme of the day follows the tools")
        XCTAssertLessThan(tasbih.frame.minY, theme.frame.minY, "The theme of the day follows Today's Light's switch")
        XCTAssertLessThanOrEqual(count.frame.maxY, theme.frame.minY, "The theme of the day follows Today's Light's card")

        XCTAssertFalse(
            app.descendants(matching: .any).matching(identifier: "today-topics").firstMatch.exists,
            "The Topics section left Today"
        )
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label MATCHES %@", "All [0-9]+ themes")).firstMatch.exists,
            "Today lists no themes"
        )
    }

    /// Launches under an RTL locale and ensures the app reaches a usable root.
    /// Exact Urdu copy is intentionally not asserted so translation edits do
    /// not make this layout smoke test brittle.
    func testUrduRTLLaunchSmoke() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(ur)", "-AppleLocale", "ur_PK", "--uitesting-complete-onboarding"]
        app.launch()
        let hasTabBar = app.tabBars.firstMatch.waitForExistence(timeout: 20)
        let hasOnboarding = app.buttons.count > 0 || app.scrollViews.count > 0
        XCTAssertTrue(hasTabBar || hasOnboarding, "Expected a usable tab shell or onboarding screen in Urdu RTL")
    }

    // MARK: - Onboarding walk-through (defensive)

    /// Advances through onboarding by tapping only buttons that exist:
    /// welcome â†’ language â†’ location â†’ calculation â†’ notifications â†’ finish.
    /// Never asserts mid-flow; the caller decides whether reaching the tab
    /// bar was possible.
    private func walkOnboarding(app: XCUIApplication) throws {
        // System permission alerts (location, notifications) are owned by
        // springboard, not the app.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

        func dismissSystemAlertIfPresent() {
            let allowLabels = ["Allow While Using App", "Allow Once", "Allow"]
            for label in allowLabels {
                let button = springboard.buttons[label]
                if button.waitForExistence(timeout: 2) {
                    button.tap()
                    return
                }
            }
        }

        func tapIfPresent(_ button: XCUIElement, timeout: TimeInterval = 5) -> Bool {
            guard button.waitForExistence(timeout: timeout), button.isEnabled else {
                return false
            }
            button.tap()
            return true
        }

        // Step 1: welcome.
        _ = tapIfPresent(app.buttons["Get Started"], timeout: 10)

        // Step 2: language â€” Continue is always enabled here.
        _ = tapIfPresent(app.buttons["Continue"])

        // Step 3: location â€” Continue stays disabled until a place is chosen.
        let useMyLocation = app.buttons["Use My Location"]
        if useMyLocation.waitForExistence(timeout: 5) {
            useMyLocation.tap()
            dismissSystemAlertIfPresent()
        }

        // Wait (bounded) for the place to resolve and Continue to enable.
        let continueButton = app.buttons["Continue"]
        let locationDeadline = Date().addingTimeInterval(25)
        while Date() < locationDeadline {
            if continueButton.exists && continueButton.isEnabled && continueButton.isHittable {
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        guard continueButton.exists && continueButton.isEnabled else {
            // No location fix available here â€” the caller will skip.
            return
        }
        continueButton.tap()

        // Step 4: calculation.
        _ = tapIfPresent(app.buttons["Continue"], timeout: 10)

        // Step 5: notifications (may raise the notification permission alert
        // if the step requests it; dismiss defensively either way).
        dismissSystemAlertIfPresent()
        _ = tapIfPresent(app.buttons["Continue"], timeout: 10)
        dismissSystemAlertIfPresent()

        // Step 6: finish.
        _ = tapIfPresent(app.buttons["Begin"], timeout: 10)
    }

    // MARK: - Shared assertions

    private func assertAllTabsExist(in app: XCUIApplication, labels: [String]? = nil) {
        for label in labels ?? tabLabels {
            XCTAssertTrue(
                app.tabBars.buttons[label].waitForExistence(timeout: 5),
                "Missing tab bar button: \(label)"
            )
        }
    }

    // MARK: - Shared steps

    /// Opens a tab. A published first-launch announcement can cover the tab
    /// bar after its accessibility elements already exist: its own Done
    /// button is used, as in the Personal Zikr test.
    private func openTab(_ label: String, in app: XCUIApplication) {
        let tab = app.tabBars.buttons[label]
        XCTAssertTrue(tab.waitForExistence(timeout: 60), "Missing tab bar button: \(label)")
        let tabReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: tab)
        if XCTWaiter.wait(for: [tabReady], timeout: 3) != .completed {
            let announcement = app.navigationBars["Announcement"]
            if announcement.waitForExistence(timeout: 15) {
                let done = announcement.buttons["Done"]
                XCTAssertTrue(done.waitForExistence(timeout: 5))
                done.tap()
            }
        }
        let visibleTab = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: tab)
        XCTAssertEqual(XCTWaiter.wait(for: [visibleTab], timeout: 15), .completed)
        tab.tap()
    }

    /// Scrolls the page until the element can be tapped.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        _ = element.waitForExistence(timeout: 5)
        for _ in 0..<10 where !(element.exists && element.isHittable) { app.swipeUp() }
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed, "Could not reach \(element)")
    }

    /// Scrolls the page a little at a time, with no flick, until the element
    /// can be tapped clear of the tab bar: for one that a full swipe could
    /// carry past the top. A drag that would start on the row of `obstacle`
    /// (Today's Light's switch, which can keep the page from moving) starts
    /// lower down instead.
    private func bringIntoView(_ element: XCUIElement, in app: XCUIApplication, clearOf obstacle: XCUIElement? = nil) {
        _ = element.waitForExistence(timeout: 10)
        let tabBarTop = app.tabBars.firstMatch.frame.minY
        for _ in 0..<30 {
            if element.exists && element.isHittable && element.frame.maxY < tabBarTop { break }
            var start: CGFloat = 0.68
            if let obstacle, obstacle.exists {
                let row = obstacle.frame.insetBy(dx: 0, dy: -12)
                let y = app.frame.height * start
                if row.minY <= y && y <= row.maxY { start = 0.80 }
            }
            // Held at its end, so the page stops where the finger does.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: start)).press(
                forDuration: 0.05,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: start - 0.24)),
                withVelocity: .default,
                thenHoldForDuration: 0.2
            )
        }
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed, "Could not reach \(element)")
    }

    /// Today's gold All tools orb, which opens the tools list. My Day's orb
    /// sits beside it.
    private func openAllTools(in app: XCUIApplication) {
        let tools = app.buttons["quick-tool-square.grid.2x2"]
        bringIntoView(tools, in: app)
        XCTAssertTrue(app.buttons["quick-tool-checklist"].exists, "My Day must stay one tap from Today")
        tools.tap()
    }

    /// The four pages the fifth tab listed as the person's own practice, in
    /// All tools: the Fasting record near the top, the other three in the
    /// last group.
    private func assertThePracticeTools(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["tool-moon.haze"].waitForExistence(timeout: 10), "All tools must list the Fasting record")
        reveal(app.buttons["tool-note.text"], in: app)
        XCTAssertTrue(app.buttons["tool-checklist"].exists, "All tools must list My Day")
        XCTAssertTrue(app.buttons["tool-checkmark.seal"].exists, "All tools must list Self-accountability")
    }

    private func waitSelected(_ element: XCUIElement, _ selected: Bool) {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "selected == %@", NSNumber(value: selected)), object: element
        )
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed)
    }

    /// Turns a switch row on ("1") or off ("0"). The switch itself sits at
    /// the row's trailing edge; these tests run in English.
    private func flip(_ toggle: XCUIElement, to value: String) {
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let flipped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: toggle)
        if XCTWaiter.wait(for: [flipped], timeout: 3) != .completed { toggle.tap() }
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 10), .completed, "The switch did not change")
    }
}
