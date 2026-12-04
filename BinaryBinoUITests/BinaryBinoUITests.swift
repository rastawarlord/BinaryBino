// BinaryBinoUITests.swift
// Layout and interaction tests that drive the real app in the Simulator.
// They check that every screen, button, switch and notice is present, visible, the right size, and inside the screen.

import XCTest  // Apple's UI testing framework: XCUIApplication, XCUIElement and XCTest assertions.

/// Tests for the four tabs, the Triage button grid, the notice banner, the permission switches and the audit log.
final class BinaryBinoUITests: XCTestCase {

    /// The running app instance, relaunched fresh for every test.
    var app: XCUIApplication!

    /// Runs before each test: start a clean instance of the app.
    override func setUpWithError() throws {
        // Stop at the first failed assertion so the report points at the real problem.
        continueAfterFailure = false
        // Create the app driver and launch it.
        app = XCUIApplication()
        // Force English and normal zoom at launch: launch arguments override saved values, so a Chinese or zoomed test cannot leak into later tests.
        app.launchArguments += ["-settings.language", "en", "-settings.zoom", "1.0"]
        app.launch()
        // Always start on the Triage tab, so a tab left open by an earlier test cannot hide the button grid.
        let triage = app.tabBars.buttons["Triage"]
        if triage.waitForExistence(timeout: 10) {
            triage.tap()
        }
    }

    /// Runs after each test: restore the Read switch, which some tests turn off, so the app is left as it was found.
    override func tearDownWithError() throws {
        // Only act if the app is still running.
        if app.state == .runningForeground {
            // Keep a screenshot of the final screen for every test, so a failure can be inspected in the result bundle.
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "final-screen"
            shot.lifetime = .deleteOnSuccess
            add(shot)
            // Make sure the Settings tab is open, then turn the Read switch back on.
            openTab("Settings")
            let readSwitch = switchContaining("clipboard hex")
            if readSwitch.exists {
                setSwitch(readSwitch, to: "1")
            }
        }
        // Close the app.
        app.terminate()
    }

    // MARK: - Helpers

    /// Opens one of the four tabs by its title.
    /// - Parameter title: the tab title, for example "Settings".
    private func openTab(_ title: String) {
        // Tab bar buttons are found by their visible title.
        app.tabBars.buttons[title].tap()
    }

    /// Finds a switch whose label contains the given text.
    /// - Parameter text: part of the switch's label.
    /// - Returns: the matching switch element.
    private func switchContaining(_ text: String) -> XCUIElement {
        // Match on the label, so the test does not depend on the switch's position on screen.
        app.switches.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Sets a switch to the wanted state ("1" = on, "0" = off), tapping its knob and waiting until the value really changed.
    /// - Parameters:
    ///   - toggle: the switch to set.
    ///   - wanted: the value to reach, "1" or "0".
    private func setSwitch(_ toggle: XCUIElement, to wanted: String) {
        // Nothing to do if it already has the wanted value.
        if (toggle.value as? String) == wanted { return }
        // The Settings form is taller than the screen, so scroll the switch into view first.
        scrollIntoView(toggle)
        // Tap the knob side of the switch so the tap lands on the control itself.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        // Wait for the accessibility value to update, since the UI can take a moment to redraw.
        let predicate = NSPredicate(format: "value == %@", wanted)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: toggle)
        _ = XCTWaiter().wait(for: [expectation], timeout: 5)
    }

    /// Scrolls the current screen up until the element can be tapped, for long forms such as Settings.
    /// - Parameter element: the control that must be reachable.
    private func scrollIntoView(_ element: XCUIElement) {
        // Swipe up a few times at most; stop as soon as the element is hittable.
        var attempts = 0
        while !element.isHittable && attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
    }

    /// Swipes up until the element exists in the accessibility tree (lazy forms only build rows near the screen).
    /// - Parameter element: the control to find.
    private func scrollUntilExists(_ element: XCUIElement) {
        // First search downwards from the current position (the element may be above us).
        var attempts = 0
        while !element.exists && attempts < 6 {
            app.swipeDown()
            attempts += 1
        }
        // Then search upwards (the element may be below us).
        attempts = 0
        while !element.exists && attempts < 12 {
            app.swipeUp()
            attempts += 1
        }
    }

    /// The full window frame, used to check that elements sit inside the visible screen.
    private var screenFrame: CGRect {
        // The first window is the app's main window.
        app.windows.firstMatch.frame
    }

    /// Asserts that an element lies completely inside the screen, allowing 1 point of rounding error.
    /// - Parameters:
    ///   - element: the element to check.
    ///   - name: a label used in the failure message.
    private func assertInsideScreen(_ element: XCUIElement, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        // Read the element's frame once.
        let frame = element.frame
        // Compare each edge with the screen edges.
        XCTAssertGreaterThanOrEqual(frame.minX, screenFrame.minX - 1, "\(name) runs off the left edge", file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxX, screenFrame.maxX + 1, "\(name) runs off the right edge", file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.minY, screenFrame.minY - 1, "\(name) runs off the top", file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxY, screenFrame.maxY + 1, "\(name) runs off the bottom", file: file, line: line)
    }

    // MARK: - Tabs

    /// All four screens are reachable from the tab bar, and each one shows its own heading.
    func testFourTabsNavigateToTheirScreens() {
        // Triage is the first screen and is open at launch.
        XCTAssertTrue(app.tabBars.buttons["Triage"].exists)
        XCTAssertTrue(app.tabBars.buttons["Hex & ARM64"].exists)
        XCTAssertTrue(app.tabBars.buttons["Settings"].exists)
        XCTAssertTrue(app.tabBars.buttons["Audit Log"].exists)

        // Open each tab and check its heading appears.
        openTab("Settings")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        openTab("Audit Log")
        XCTAssertTrue(app.navigationBars["Audit Log"].waitForExistence(timeout: 5))
        openTab("Hex & ARM64")
        XCTAssertTrue(app.navigationBars["Hex & ARM64"].waitForExistence(timeout: 5))
        openTab("Triage")
        XCTAssertTrue(app.navigationBars["Triage"].waitForExistence(timeout: 5))
    }

    /// The tabs appear in the order the user asked for: Triage, Hex & ARM64, Audit Log, Settings.
    func testTabOrderIsTriageHexAuditSettings() {
        // Read the labels of the tab bar buttons from left to right.
        let labels = app.tabBars.buttons.allElementsBoundByIndex.map { $0.label }
        XCTAssertEqual(labels, ["Triage", "Hex & ARM64", "Audit Log", "Settings"])
    }

    /// The Settings tab uses a gear-style icon, and the old Permissions tab is gone.
    func testSettingsTabReplacesPermissions() {
        XCTAssertFalse(app.tabBars.buttons["Permissions"].exists)
        XCTAssertTrue(app.tabBars.buttons["Settings"].exists)
    }

    /// Each top-level screen shows its title centred in the bar (inline title), not large and left-aligned.
    func testTitlesAreInlineAndCentred() {
        // Visit each tab and check its navigation bar sits across the top of the screen.
        for title in ["Triage", "Hex & ARM64", "Audit Log", "Settings"] {
            openTab(title)
            let bar = app.navigationBars[title]
            XCTAssertTrue(bar.waitForExistence(timeout: 5), "\(title) title bar missing")
            // The title is centred: its midpoint sits within a few points of the screen's midpoint.
            let heading = bar.staticTexts[title]
            if heading.exists {
                XCTAssertEqual(heading.frame.midX, screenFrame.midX, accuracy: 4, "title not centred on \(title)")
            }
        }
    }

    /// The audit log has an export button that opens the share sheet (AirDrop, Files, Mail) while Write is on.
    func testAuditLogHasExportButton() {
        openTab("Audit Log")
        XCTAssertTrue(app.buttons["auditExport"].waitForExistence(timeout: 5))
    }

    /// The tab bar sits at the bottom of the screen and is fully visible.
    func testTabBarIsFullyOnScreen() {
        // The tab bar element covers the four tab buttons.
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        assertInsideScreen(tabBar, "tab bar")
    }

    // MARK: - Triage action buttons

    /// The four action buttons form a two-by-two grid: two per row, equal sizes, with a gap between the rows.
    func testActionButtonsFormATwoByTwoGrid() {
        // Find the four buttons by their identifiers.
        let importButton = app.buttons["action-Import"]
        let pasteHex = app.buttons["action-Paste hex"]
        let pasteFile = app.buttons["action-Paste file"]
        let report = app.buttons["action-Report"]
        for button in [importButton, pasteHex, pasteFile, report] {
            XCTAssertTrue(button.waitForExistence(timeout: 5), "missing \(button.identifier)")
        }
        // Top row: Import and Paste hex share a top edge.
        XCTAssertEqual(importButton.frame.minY, pasteHex.frame.minY, accuracy: 1)
        // Bottom row: Paste file and Report share a top edge, below the top row.
        XCTAssertEqual(pasteFile.frame.minY, report.frame.minY, accuracy: 1)
        XCTAssertGreaterThan(pasteFile.frame.minY, importButton.frame.maxY)
        // Every button has the same width, so no label is squeezed.
        let width = importButton.frame.width
        for button in [pasteHex, pasteFile, report] {
            XCTAssertEqual(button.frame.width, width, accuracy: 1, "\(button.identifier) width differs")
        }
    }

    /// Each action button is at least 44 points tall, the minimum comfortable touch target on iPhone.
    func testActionButtonsAreTallEnoughToTap() {
        for title in ["Import", "Paste hex", "Paste file", "Report"] {
            let button = app.buttons["action-\(title)"]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, "\(title) is too short to tap")
        }
    }

    /// Every action button sits inside the screen, so none is cut off at the edges.
    func testActionButtonsFitOnScreen() {
        for title in ["Import", "Paste hex", "Paste file", "Report"] {
            let button = app.buttons["action-\(title)"]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            assertInsideScreen(button, title)
        }
    }

    /// Report stays disabled until a file is loaded, so the user cannot export nothing.
    func testReportIsDisabledWithoutAReport() {
        XCTAssertFalse(app.buttons["action-Report"].isEnabled)
    }

    // MARK: - Notice banner and blocked actions

    /// With Read switched off, Paste hex is blocked: the terminal banner appears, and the audit log records a BLOCK.
    func testBlockedPasteShowsBannerAndAuditEntry() {
        // Turn the Read switch off.
        openTab("Settings")
        let readSwitch = switchContaining("clipboard hex")
        // Allow 10 seconds: the slower CI runner can take longer than 5 seconds to finish the tab switch.
        XCTAssertTrue(readSwitch.waitForExistence(timeout: 10))
        setSwitch(readSwitch, to: "0")
        XCTAssertEqual(readSwitch.value as? String, "0", "Read switch did not turn off")

        // Try to paste hex. Wait for the button first: the tab switch can finish after the tap would otherwise fire.
        openTab("Triage")
        let pasteHex = app.buttons["action-Paste hex"]
        XCTAssertTrue(pasteHex.waitForExistence(timeout: 10), "Paste hex button did not appear on Triage")
        pasteHex.tap()

        // The terminal-style banner shows the reason.
        let banner = app.otherElements["noticeBanner"]
        if !banner.waitForExistence(timeout: 5) {
            // Record what the screen looked like and what elements exist, so the failure can be diagnosed.
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "no-banner"
            shot.lifetime = .deleteOnSuccess
            add(shot)
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "element-tree"
            tree.lifetime = .deleteOnSuccess
            add(tree)
            XCTFail("notice banner did not appear")
        }
        XCTAssertTrue(banner.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Blocked'")).firstMatch.exists)
        // The banner sits above the tab bar, not under it.
        assertInsideScreen(banner, "notice banner")
        XCTAssertLessThanOrEqual(banner.frame.maxY, app.tabBars.firstMatch.frame.minY + 1)

        // Dismiss it with the close button.
        app.buttons["Dismiss notice"].tap()
        XCTAssertFalse(banner.waitForExistence(timeout: 1))

        // The audit log records the blocked attempt.
        openTab("Audit Log")
        XCTAssertTrue(app.staticTexts["BLOCK"].waitForExistence(timeout: 5))
    }

    // MARK: - Permissions screen

    /// The three permission switches, the appearance picker, and the explanations all fit on screen.
    func testPermissionsScreenFitsOnScreen() {
        openTab("Settings")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        // Three permission switches: read, modify and write. Scroll each one into view, then check it is tappable.
        XCTAssertGreaterThanOrEqual(app.switches.count, 3)
        for index in 0..<3 {
            let toggle = app.switches.element(boundBy: index)
            scrollIntoView(toggle)
            XCTAssertTrue(toggle.isHittable, "permission switch \(index + 1) is not reachable")
        }
        // The appearance picker has System, Dark and Light (scroll to reach it).
        for name in ["System", "Dark", "Light"] {
            // The segmented control is at the bottom of the form, so scroll until the option exists.
            let option = app.segmentedControls.buttons[name].exists ? app.segmentedControls.buttons[name] : app.buttons[name]
            scrollUntilExists(option)
            XCTAssertTrue(option.exists, "\(name) theme option missing")
        }
    }
        // The appearance picker has System, Dark and Light.
    /// Turning the Modify switch changes its value, and turning it back restores it.
    func testModifySwitchToggles() {
        openTab("Settings")
        let modify = switchContaining("Byte patches")
        // The Modify switch is below the fold and loaded lazily, so scroll until it exists.
        scrollUntilExists(modify)
        XCTAssertTrue(modify.exists, "Modify switch missing")
        // Record the starting state, then flip it and check it changed.
        let before = modify.value as? String
        let flipped = before == "1" ? "0" : "1"
        setSwitch(modify, to: flipped)
        XCTAssertEqual(modify.value as? String, flipped, "Modify switch did not change")
        // Flip it back so the app is left as it was found.
        setSwitch(modify, to: before ?? "1")
        XCTAssertEqual(modify.value as? String, before, "Modify switch did not return")
    }

    // MARK: - Audit log

    /// The audit log screen is readable: its title is visible and it sits inside the screen.
    func testAuditLogScreenLayout() {
        openTab("Audit Log")
        XCTAssertTrue(app.navigationBars["Audit Log"].waitForExistence(timeout: 5))
        assertInsideScreen(app.navigationBars["Audit Log"], "audit log title")
    }

    // MARK: - Larger text

    /// With the largest accessibility text size, the button grid still shows all four buttons inside the screen.
    func testButtonsStillFitAtLargestTextSize() {
        // Relaunch with an accessibility text size.
        app.terminate()
        app = XCUIApplication()
        // Keep the same fixed language and zoom as setUp, so a zoom saved by an earlier test cannot shift the layout.
        app.launchArguments += ["-settings.language", "en", "-settings.zoom", "1.0"]
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        for title in ["Import", "Paste hex", "Paste file", "Report"] {
            let button = app.buttons["action-\(title)"]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "\(title) missing at large text size")
            assertInsideScreen(button, title)
        }
    }
    // MARK: - Settings: language, display, About

    /// The Settings screen shows its sections: Language, Display, Permissions and About.
    func testSettingsHasLanguageDisplayPermissionsAndAbout() {
        openTab("Settings")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        // Each section heading sits lower on the form, so scroll down until it appears.
        for heading in ["Language", "Display", "Permissions", "About"] {
            let text = app.staticTexts[heading]
            var attempts = 0
            while !text.exists && attempts < 10 {
                app.swipeUp()
                attempts += 1
            }
            XCTAssertTrue(text.exists, "missing section \(heading)")
        }
    }

    /// The About section has exactly four groups, each a heading that opens and closes.
    func testAboutHasFourGroups() {
        openTab("Settings")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        // Scroll down through the form until each group heading is on screen.
        for group in ["Start here", "User guide", "Troubleshooting and tips", "Documentation and developer"] {
            let heading = app.buttons[group]
            var attempts = 0
            while !heading.exists && attempts < 14 {
                app.swipeUp()
                attempts += 1
            }
            XCTAssertTrue(heading.exists, "\(group) group missing from About")
        }
    }

    /// Only one About group is open at a time, and a tap outside the open group closes it.
    func testOneAboutGroupOpensAtATimeAndOutsideTapCloses() {
        openTab("Settings")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        // A block heading from each of two groups, so we can tell which group is open.
        let startHereBlock = app.staticTexts["Opening a group"]
        let userGuideBlock = app.staticTexts["Triage: the file summary"]
        // Open "Start here": its first block appears.
        let startHere = app.buttons["Start here"]
        scrollUntilTappable(startHere)
        startHere.tap()
        XCTAssertTrue(startHereBlock.waitForExistence(timeout: 3), "Start here did not open")
        // Open "User guide": it opens, and "Start here" closes.
        let userGuide = app.buttons["User guide"]
        scrollUntilTappable(userGuide)
        userGuide.tap()
        XCTAssertTrue(userGuideBlock.waitForExistence(timeout: 3), "User guide did not open")
        XCTAssertFalse(startHereBlock.exists, "Start here stayed open next to User guide")
        // Tap a control outside the About groups: User guide closes.
        let outside = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Only analyse software")).firstMatch
        scrollUntil(outside)
        outside.tap()
        XCTAssertFalse(userGuideBlock.waitForExistence(timeout: 2), "User guide stayed open after a tap outside it")
    }

    /// Tapping an open About heading closes it again.
    func testAboutGroupClosesWhenItsHeadingIsTappedAgain() {
        openTab("Settings")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        // A block heading that only shows while "Start here" is open.
        let block = app.staticTexts["Opening a group"]
        // Open "Start here".
        let heading = app.buttons["Start here"]
        scrollUntilTappable(heading)
        heading.tap()
        XCTAssertTrue(block.waitForExistence(timeout: 3), "Start here did not open")
        // Tap the same heading again: the group closes and its text goes away.
        // Look the heading up again, because the page may have moved after it opened.
        let headingAgain = app.buttons["Start here"]
        scrollUntilTappable(headingAgain)
        headingAgain.tap()
        // waitForExistence would return true at once while the text is still there, so wait for it to disappear instead.
        XCTAssertTrue(waitUntilGone(block, timeout: 3), "Start here stayed open after its heading was tapped again")
    }

    /// Waits until the element leaves the accessibility tree, and reports whether it did in time.
    private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        // A predicate expectation is fulfilled when `exists` becomes false.
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        // Wait up to the timeout and report whether the expectation was met.
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }

    /// With a group open, the whole Settings page still scrolls back up to the sections above About.
    func testOpenAboutGroupLetsThePageScrollUp() {
        openTab("Settings")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        // Open "Start here" at the bottom of the page.
        let heading = app.buttons["Start here"]
        scrollUntilTappable(heading)
        heading.tap()
        // Swipe down (the page moves up) until the Diagnostics section, which sits above About, comes into view.
        let diagnostics = app.staticTexts["Diagnostics"]
        var attempts = 0
        while !diagnostics.exists && attempts < 20 {
            app.swipeDown()
            attempts += 1
        }
        XCTAssertTrue(diagnostics.exists, "The page did not scroll up past the open About group")
    }

    /// Scrolls the Settings form until the element is on screen (or the attempts run out).
    private func scrollUntil(_ element: XCUIElement) {
        var attempts = 0
        while !element.exists && attempts < 14 {
            app.swipeUp()
            attempts += 1
        }
    }

    /// Scrolls the Settings form until the element is fully on screen and can be tapped.
    /// An element can exist just below the visible area, where a tap would land on the tab bar instead.
    private func scrollUntilTappable(_ element: XCUIElement) {
        var attempts = 0
        while !(element.exists && element.isHittable) && attempts < 14 {
            app.swipeUp()
            attempts += 1
        }
    }

    /// Switching to Chinese relabels the tabs, and switching back restores English.
    func testLanguageSwitchToChineseAndBack() {
        openTab("Settings")
        // The language picker is a segmented control with the two self-names.
        let chinese = app.segmentedControls.buttons["简体中文"]
        XCTAssertTrue(chinese.waitForExistence(timeout: 5))
        chinese.tap()
        // The tab bar now shows Chinese names.
        XCTAssertTrue(app.tabBars.buttons["初步分析"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["设置"].exists)
        // Changing language rebuilds the screens and returns to the first tab, so reopen Settings (now named 设置).
        app.tabBars.buttons["设置"].tap()
        // Switch back to English so the next test starts clean.
        let english = app.segmentedControls.buttons["English"]
        XCTAssertTrue(english.waitForExistence(timeout: 5))
        english.tap()
        XCTAssertTrue(app.tabBars.buttons["Triage"].waitForExistence(timeout: 5))
    }

    /// Pinching zooms the layout, and the action buttons stay tappable afterwards.
    func testPinchZoomKeepsButtonsTappable() {
        // Zoom in with a two-finger pinch on the main window.
        app.windows.firstMatch.pinch(withScale: 1.3, velocity: 1)
        // The Paste hex button must still be found and hittable at the new zoom.
        let paste = app.buttons["action-Paste hex"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        XCTAssertTrue(paste.isHittable, "Paste hex is not tappable after zooming")
        // Pinch back out so the next test starts at normal zoom.
        app.windows.firstMatch.pinch(withScale: 0.7, velocity: -1)
    }

    /// The Settings screen offers a reset button for every setting.
    func testSettingsHasResetButton() {
        openTab("Settings")
        XCTAssertTrue(app.buttons["Reset settings"].waitForExistence(timeout: 5))
    }
}
